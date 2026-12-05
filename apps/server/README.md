# apps/server

The Phoenix application: the modular monolith with one context per bounded context, the scheduler and the HTTP API. It writes the OpenAPI spec to `api/openapi.json`. See [Stack](../../docs/design.md#stack) and [Architecture](../../docs/design.md#architecture).

It is an HTTP API only: the web UI is the SvelteKit app in `apps/web`, so there are no HTML views, assets, LiveView, sessions or mailer here.

## Names

- OTP application: `janus_server` (the Phoenix generator reserves `server`).
- Modules: `Server` for the core, `ServerWeb` for the router and controllers.
- Release: `server`, so the start script is `bin/server` and migrations run with `bin/server eval "Server.Release.migrate()"`. Start it with `PHX_SERVER=true bin/server start` to serve HTTP.

## Health

`GET /health` runs `SELECT 1` against the database. It answers `200` with `{"status":"ok"}` when the query succeeds, and `503` with `{"status":"unavailable"}` when it fails, so the container health check marks an instance that cannot reach Postgres as unhealthy. Production reads `DATABASE_URL`, `SECRET_KEY_BASE` and `PHX_HOST` from the environment, and `BIND_ADDRESS` when set (see `config/runtime.exs` and [Bind address](#bind-address)).

## HTTPS in production

Coolify's proxy terminates TLS and passes the scheme the client used in `X-Forwarded-Proto`. In production (`force_ssl` in `config/prod.exs`), the server redirects a request that came through the proxy over plain HTTP to HTTPS, and sets HSTS on HTTPS responses. It leaves two kinds of request alone: `/health`, which the container health check calls over plain HTTP, and requests without `X-Forwarded-Proto`, which come straight from the container network, such as the web app and the bot calling `http://server:4000` (`ServerWeb.ForceSSL`). `test/server_web/force_ssl_test.exs` runs those options through `Plug.SSL`.

Treating a request without `X-Forwarded-Proto` as internal is safe only while the proxy is the one way in from outside:

- Never publish the server's port: no port mapping on its Coolify resource. A browser reaching `http://<host>:4000` directly would be served plain HTTP, with no redirect and no HSTS.
- Keep Coolify's Traefik on 2.11.9, 3.1.3 or later. Older releases let a client drop the `X-Forwarded` headers by listing them in its `Connection` header ([CVE-2024-45410](https://nvd.nist.gov/vuln/detail/CVE-2024-45410)).

What the proxy does with the header, checked on 2026-12-05 with a header-echo container behind it:

- Coolify runs `traefik:v3.8` (3.8.0). Both entrypoints, `http` (port 80) and `https` (port 443), trust `X-Forwarded-*` headers only from Cloudflare's address ranges (`forwardedHeaders.trustedIPs`; `insecure` is off).
- From any other address, Traefik drops the value the client sent and sets the scheme it received: a forged `X-Forwarded-Proto: http` over HTTPS arrives as `https`, and a forged `https` over HTTP arrives as `http`.
- From Cloudflare's ranges, Traefik keeps the value it gets, and Cloudflare always sets it to the scheme the visitor used, replacing a forged one. Cloudflare proxies the subdomains in Full (strict) mode and passes a visitor's plain HTTP request on to port 80, where the server's redirect applies.
- `Connection: X-Forwarded-Proto` removes nothing, through Cloudflare or straight to the server's public IP.

Cloudflare's ranges are trusted although the server's IP is public (`driky.lol` is DNS only), so a client can skip Cloudflare. That client is then untrusted, and Traefik overwrites its header. Anyone can also send requests from Cloudflare's ranges, through a Cloudflare zone of their own pointed at our IP, and Traefik keeps what Cloudflare passes on; a forged header there only changes the sender's own request, never a visitor's. Never treat a missing `X-Forwarded-Proto` as proof that a request is internal for anything but this redirect, such as authorization.

## Bind address

In production the endpoint listens on the address in `BIND_ADDRESS` (`config/runtime.exs`):

| Value | Listens on |
| --- | --- |
| unset, or `::` | IPv6 and, through Linux's dual stack, IPv4 too |
| `0.0.0.0` | IPv4 only |

Keep the default. Coolify's Docker networks have IPv6 off, but the host kernel keeps it on, so `::` binds and takes IPv4 connections there (checked on 2026-12-05 on the `coolify` network). Set `BIND_ADDRESS=0.0.0.0` only in a container whose kernel has IPv6 off (`net.ipv6.conf.all.disable_ipv6=1`), where binding `::` stops the release at boot with `eafnosupport`. A value that is not an IP address stops the release at boot with an error naming the variable. `test/runtime_config_test.exs` reads `config/runtime.exs` with each value.

## API contract

Routes under `/api` form the HTTP API that the bot and the web app use. Each one declares its OpenAPI operation in its controller with `OpenApiSpex.ControllerSpecs`, and its request and response schemas live under `lib/server_web/schemas`. `ServerWeb.ApiSpec` collects the operations from the router, and `mix api.spec` writes the spec to [`api/openapi.json`](../../api/openapi.json) with sorted keys, so regenerating an unchanged spec produces no diff. `mix api.gen`, an alias in `mix.exs`, runs `compile --force`, `mix api.spec` and then `mix api.gen.clients` (`Mix.Tasks.Api.Gen.Clients`), which regenerates both clients in `packages/` from the spec; run it after any change to the API. `mix api.check`, another alias, runs `mix api.gen` and then `mix api.drift`, which fails if the spec or a generated client differs from the last commit; CI runs it to catch contract drift. The forced compile keeps an edit that Mix's change detection misses (same second, same file size) from producing a stale spec. Controller tests check responses against the spec with `OpenApiSpex.TestAssertions.assert_operation_response/2`. Schemas set `additionalProperties: false`, so a field the spec does not describe fails those tests.

`GET /api/ping` answers `200` with `{"message":"pong"}`. `/health` is an operations endpoint for the container health check, not part of the contract.

## Boundaries

The dependency direction is checked at compile time by [boundary](https://hex.pm/packages/boundary) (see [Code quality](../../docs/design.md#code-quality)). A call the rules below do not allow fails `mix compile`, and so `mix test`, the dev server's code reloader and CI: the `compile.boundary` alias in `mix.exs` passes `--warnings-as-errors` to the boundary compiler alone. A module that belongs to no boundary fails the same way.

| Boundary | Holds | May use |
| --- | --- | --- |
| `Server` | The bounded contexts, as sub-boundaries, and the platform modules (`Health`, `Release`) | Its own sub-boundaries' exports |
| `Server.Repo` | The Ecto repo; a sub-boundary that `Server` does not export | No other boundary |
| `Server.<Context>` | One bounded context: its root module is its public API, plus the modules it exports | What it lists in `deps`: `Server.Repo`, other contexts |
| `Server.<Context>.Domain` | Entities, value objects, domain events | Nothing outside itself, not even a library |
| `Server.<Context>.Application` | Use cases | `Domain` only |
| `Server.<Context>.Infrastructure` | Repositories, gateways, other adapters | `Domain`, `Application` and the context's `deps` |
| `ServerWeb` | Router, controllers, JSON schemas, `ApiSpec`, and the `api.spec`, `api.gen.clients` and `api.drift` Mix tasks | `Server` and what it exports: each context's public API |
| `Server.Application` | The composition root that starts everything | `Server`, `ServerWeb`; it also names unexported modules to supervise (see below) |

boundary checks calls, not module names used as values: its `aliases` check is off. That lets the composition roots, `Server.Application` here and `Bot.Application` in the bot, name the processes they supervise (`Server.Repo`, `ServerWeb.Telemetry`, a context's infrastructure processes) without the boundaries that own them exporting them, since wiring the system is their job. Only a composition root may do this; everywhere else, use a module only through its boundary's exports, even as a value.

`Server.Layer` declares the three layers of a context, so their rules live in one place. `test/server/layer_test.exs` and `test/server/layer_violation_test.exs` compile small projects laid out this way (built by `Server.LayerFixture`) to show the allowed calls compiling and each kind of wrong-way call failing. `Server.DataCase` and `ServerWeb.ConnCase` are test support, so their checks are off.

### Adding a context

A context is a sub-boundary of `Server` with one sub-boundary per layer. For a context `Planning`:

```elixir
defmodule Server.Planning do
  # The public API. deps lists what the Infrastructure layer may use: the
  # Repo here, and the root of any other context it calls.
  use Boundary, deps: [Server.Repo], exports: [Domain.EventId]
end

defmodule Server.Planning.Domain do
  use Server.Layer, layer: :domain, exports: [EventId]
end

defmodule Server.Planning.Application do
  use Server.Layer, layer: :application, exports: [ConfirmDate]
end

defmodule Server.Planning.Infrastructure do
  use Server.Layer, layer: :infrastructure
end
```

Then add `{Planning, :all}` to the `exports` of `Server`, so `ServerWeb` may use `Server.Planning` and what it exports. The root module calls the use cases the Application layer exports; nothing outside the context reaches a layer directly. Define each layer with its full name (`defmodule Server.Planning.Application`), not as a module nested inside `defmodule Server.Planning`: nesting aliases `Application` to the layer for the rest of that module, hiding Elixir's `Application`.

- **Calling another context:** list it in the context root's `deps`. Only the Infrastructure layer inherits it, and only the other context's root module and exports are reachable.
- **A library in Domain or Application:** these layers are strict, so they reach no library outside Elixir's standard library, and `Logger` counts as one. To allow one, list it in the layer's `deps` (`use Server.Layer, layer: :application, deps: [Logger]`), in the context root's `deps` and in `Server`'s `deps`.
- **A new Mix task:** tasks live in `Mix.Tasks`, outside every boundary, so classify each with `use Boundary, classify_to: ServerWeb` (or the boundary whose modules it calls).

Setup steps are in the root [README](../../README.md#server).
