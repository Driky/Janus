# apps/server

The Phoenix application: the modular monolith with one context per bounded context, the scheduler and the HTTP API. It writes the OpenAPI spec to `api/openapi.json`. See [Stack](../../docs/design.md#stack) and [Architecture](../../docs/design.md#architecture).

It is an HTTP API only: the web UI is the SvelteKit app in `apps/web`, so there are no HTML views, assets, LiveView, sessions or mailer here.

## Names

- OTP application: `janus_server` (the Phoenix generator reserves `server`).
- Modules: `Server` for the core, `ServerWeb` for the router and controllers.
- Release: `server`, so the start script is `bin/server` and migrations run with `bin/server eval "Server.Release.migrate()"`. Start it with `PHX_SERVER=true bin/server start` to serve HTTP.

## Health

`GET /health` runs `SELECT 1` against the database. It answers `200` with `{"status":"ok"}` when the query succeeds, and `503` with `{"status":"unavailable"}` when it fails, so the container health check marks an instance that cannot reach Postgres as unhealthy. Production reads `DATABASE_URL`, `SECRET_KEY_BASE`, `PHX_HOST`, `BOT_API_TOKEN` and `WEB_API_TOKEN` from the environment (see [Deployment](#deployment)). `/health` takes no API token (see [API tokens](#api-tokens)). The endpoint leaves healthy `/health` requests out of the log, since Coolify calls it every few seconds. A failing one keeps only its response line ("Sent 503 in ..."), which explains why Coolify restarts the server; the "GET /health" request line is always dropped, because Phoenix asks for the log level when the request starts, before any status is set (`ServerWeb.Endpoint.log_level/1`).

## API tokens

Every route under `/api` requires a client's API token, sent as `Authorization: Bearer <token>`; `/health` stays open, since Coolify's health check sends none. Each client has its own token, so one can be rotated or revoked without breaking the other: the bot's is `BOT_API_TOKEN`, the web app's `WEB_API_TOKEN`. On the client side both are named `SERVER_API_TOKEN`, next to `SERVER_BASE_URL`.

`ServerWeb.RequireApiToken`, a plug in the router's `/api` pipeline that runs before content negotiation (so a request without a token gets `401` whatever its `Accept` header, never `406`), reads the header (the scheme in any letter case, as RFC 7235 allows) and compares the token with every client's using `Plug.Crypto.secure_compare`, checking them all without stopping at a match. A missing header, a malformed one (another scheme, no token, extra parts) or an unknown token gets `401` with `{"errors":{"detail":"Unauthorized"}}`, the `ErrorResponse` of the API spec, and a `www-authenticate: Bearer` header, and no controller runs. It logs each refusal once at info with its reason (no Authorization header, a malformed one or an unknown token), never the header or the token. Info, not warning: internet scanners reach the public host, and a misconfigured client of ours logs its own warning. A request it lets through gets the client that called, `:bot` or `:web`, in `conn.assigns.api_client` and in the Logger metadata (`api_client=bot` on its log lines). Phoenix's own request lines do not print headers.

A token must be at least 32 characters, all visible ASCII (`0x21` to `0x7E`: no spaces, control characters or newlines, which would break the header). Generate one with:

```sh
openssl rand -hex 32
```

Production refuses to start when either variable is missing or empty, breaks that rule, equals either development default, or equals the other one (revoking one client would revoke both), and the message names the variable and the rule, never the value. Development uses the variables when set, checked by the same shape rule, and otherwise the defaults `dev-only-bot-api-token-not-for-production` and `dev-only-web-api-token-not-for-production`, which the bot and the web app send when their own `SERVER_API_TOKEN` is unset, so the three apps work together with nothing set. The tests set fixed tokens in `config/test.exs`.

To rotate one client's token, generate a new one, set it as that client's variable on the server (`BOT_API_TOKEN` or `WEB_API_TOKEN`) and as `SERVER_API_TOKEN` on that client, then redeploy both, the server first. Requests from that client fail with `401` between the two deploys; the other client is not affected.

First rollout of the tokens: set all four variables in Coolify before the new images deploy (`BOT_API_TOKEN` and `WEB_API_TOKEN` on the server, `SERVER_API_TOKEN` on the bot and on the web app). A new server without them refuses to start, already at the migrate step, which reads `config/runtime.exs`, and the old container keeps serving. Then deploy the bot and the web app first, and the server after them: the old server ignores the extra `Authorization` header, while a new server would answer `401` to the old clients, which send none.

## HTTPS in production

Coolify's proxy terminates TLS and passes the scheme the client used in `X-Forwarded-Proto`. In production (`force_ssl` in `config/prod.exs`), the server redirects a request that came through the proxy over plain HTTP to HTTPS, and sets HSTS on HTTPS responses. It leaves two kinds of request alone: `/health`, which the container health check calls over plain HTTP, and requests without `X-Forwarded-Proto`, which come straight from the container network, such as the web app and the bot calling `http://janus-server:4000` (`ServerWeb.ForceSSL`). `test/server_web/force_ssl_test.exs` runs those options through `Plug.SSL`.

Treating a request without `X-Forwarded-Proto` as internal is safe only while the proxy is the one way in from outside:

- Never publish the server's port: no port mapping on its Coolify resource. A browser reaching `http://<host>:4000` directly would be served plain HTTP, with no redirect and no HSTS.
- Keep Coolify's Traefik on 2.11.9, 3.1.3 or later. Older releases let a client drop the `X-Forwarded` headers by listing them in its `Connection` header ([CVE-2024-45410](https://nvd.nist.gov/vuln/detail/CVE-2024-45410)).

## Deployment

Coolify builds the server's image from [`Dockerfile`](Dockerfile), with this folder as the build context: the server has no path dependencies, and nothing it compiles for production reads outside the folder. `.dockerignore` keeps the context to `mix.exs`, `mix.lock`, `config/`, `lib/` and `priv/`.

- **Builder:** `erlang:29.0.6-slim`, pinned by tag and digest. No published image pairs Elixir 1.20.3 with OTP 29.0.6, the versions `mise.toml` pins, so the builder installs Elixir 1.20.3 from its official release for OTP 29 and checks the release's published SHA-256. Hex 2.7.0 and rebar3 3.28.0 match CI. It fetches the production dependencies with `mix deps.get --only prod --check-locked`, which fails when `mix.lock` is out of date, then builds the `server` release.
- **Runner:** `debian:trixie-*-slim`, pinned by tag and digest: Debian 13, the release the Erlang image is built on, so the ERTS shipped in the release finds the same libraries. It adds those libraries, CA certificates and `curl` for Coolify's health check, runs the release as the unprivileged `server` user from `/app`, and sets `PHX_SERVER=true`. The release belongs to root, so the `server` user can read it but not change it: a compromised server process cannot persist by rewriting its own code or config, which stays as built until the next deploy. The release's runtime writes go to `/tmp` instead (`RELEASE_TMP` and `ERL_CRASH_DUMP`). Its start command runs the migrations, then `exec`s `bin/server start` (see [Migrations](#migrations)). It turns Erlang distribution off (see [Distribution](#distribution)). It declares port 4000 with `EXPOSE`, which publishes nothing. It has no `HEALTHCHECK`: Coolify runs its own.
- **Behind a TLS-intercepting proxy:** the download steps take an optional build secret, `ca_bundle`, mounted over the system CA bundle for that step only. Coolify passes none. Pass a full CA bundle with `--secret id=ca_bundle,src=<path>` when your network re-signs TLS.

The release reads its configuration when it starts (`config/runtime.exs`), so none of it is baked into the image:

| Variable | Required | Use |
| --- | --- | --- |
| `DATABASE_URL` | Yes | `ecto://USER:PASS@HOST/DATABASE` |
| `SECRET_KEY_BASE` | Yes | At least 64 bytes; generate one with `openssl rand -base64 48` or `mix phx.gen.secret` |
| `PHX_HOST` | Yes | The public hostname, which the HTTPS redirect goes to |
| `BOT_API_TOKEN` | Yes | The bot's API token, the bot's `SERVER_API_TOKEN`; at least 32 visible ASCII characters (see [API tokens](#api-tokens)) |
| `WEB_API_TOKEN` | Yes | The web app's API token, the web app's `SERVER_API_TOKEN`; same rule, and different from `BOT_API_TOKEN` |
| `PORT` | No | The HTTP port, 4000 by default |
| `POOL_SIZE` | No | Database connections, 10 by default |
| `ECTO_IPV6` | No | `true` or `1` to reach the database over IPv6 |

The server listens on every IPv4 address (`0.0.0.0`), not the IPv6 wildcard Phoenix generates. IPv4 is all it needs, since Traefik and the other containers reach it over the Docker network's IPv4, and binding the IPv6 wildcard makes the release exit with `eafnosupport` on a host whose kernel has no IPv6 support.

### Migrations

The image's start command migrates, then starts the server, in the new container:

```sh
bin/server eval 'Server.Release.migrate()' && exec bin/server start
```

`Server.Release.migrate()` raises when the database cannot be reached or a migration fails, so the container exits non-zero before the server listens. It never turns healthy, and Coolify's rolling update keeps the old container serving. `exec` replaces the shell with the release, so once the server starts, `docker stop`'s SIGTERM reaches the BEAM and the server shuts down cleanly.

While the migrations run, PID 1 is still `sh`, which ignores SIGTERM. A `docker stop` during a migration waits for Docker's stop timeout, then kills the container. Postgres rolls back a transactional migration whose connection drops, so killing one leaves nothing behind; only a migration with `@disable_ddl_transaction` (a concurrent index, for example) can be left half done, so write those to be safe to run again.

Coolify's pre-deployment command stays empty, because it runs in the wrong container. Coolify 4.7.10 (`app/Jobs/ApplicationDeploymentJob.php`, `run_pre_deployment_command()`) runs it before building the new image, with `docker exec` into the container already running, and skips it when none runs. The first deploy would then run no migration, and every later deploy would run the previous image's migrations, one deploy late. The post-deployment command runs only after traffic has switched, and its failure is only a warning.

- **Restored outbox:** after the migrations, `Server.Release.migrate()` runs `Server.DomainEvents.adopt_restored_rows/0`, which folds an outbox restored into a new Postgres cluster into transaction 0 and changes nothing on every other start (see [Domain events](#domain-events)). After restoring the database, restart the bot as well, so it reads the outbox from the start.
- **Rolling back the outbox's order:** a server older than the change that records each outbox row's transaction ID reads the outbox by sequence. While the rolled-back container and the current one overlap, the current one appends without the lock the old one relies on, and the old one, reading by sequence, can skip rows for good for a bot connected to it. After rolling back to such a version, restart the bot, so it reads from the start.
- **Startup time:** the migrations run before the server listens, so a long one counts toward Coolify's health check. Raise the health check's start period before deploying one.
- **Several replicas:** each container would migrate when it starts. Ecto's migration lock (by default, `LOCK TABLE schema_migrations` inside each migration's transaction) makes them take turns. The server runs one replica.

### Distribution

The image sets `RELEASE_DISTRIBUTION=none`. With the release's default, distribution would start epmd on port 4369 and a distribution listener on a random port, both reachable from every container on the Docker network and guarded only by the cookie baked into the image. Nothing needs it. The cost is that every `bin/server` command that connects to the running node fails: `remote`, `rpc`, `stop`, `restart` and `pid`. Run code in the server's container with `docker exec` and `bin/server eval` instead, which starts a VM of its own next to the server, and stop the container with `docker stop`, which sends the server SIGTERM:

```bash
docker exec <server container> bin/server eval "Server.Release.migrate()"
```

### Run the image locally

From the repository root, with Postgres up (`docker compose up -d db`):

1. Build the image:

   ```bash
   docker build -t janus-server apps/server
   ```

2. Create a database for it on the compose Postgres, and set the variables. The release reads all of them for every command, migrations included:

   ```bash
   docker compose exec db createdb -U postgres janus_release
   export SECRET_KEY_BASE="$(openssl rand -base64 48)"
   export DATABASE_URL=ecto://postgres:postgres@db/janus_release PHX_HOST=localhost
   export BOT_API_TOKEN="$(openssl rand -hex 32)" WEB_API_TOKEN="$(openssl rand -hex 32)"
   ```

3. Start the server on the compose network. It runs the migrations first, as in production; `docker logs janus-server` shows them before `Running ServerWeb.Endpoint`. The port is mapped to loopback here only so you can call it; production maps none:

   ```bash
   docker run -d --name janus-server --network janus_default -p 127.0.0.1:4000:4000 -e DATABASE_URL -e SECRET_KEY_BASE -e PHX_HOST -e BOT_API_TOKEN -e WEB_API_TOKEN janus-server
   curl -i http://localhost:4000/health
   ```

4. Run a database task in the running container when you need one. `Server.Release.rollback(Server.Repo, <version>)` reverts the migrations down to that version:

   ```bash
   docker exec janus-server bin/server eval "Server.Release.rollback(Server.Repo, <version>)"
   ```

5. Clean up:

   ```bash
   docker rm -f janus-server
   docker compose exec db dropdb -U postgres janus_release
   ```

### Coolify settings

| Setting | Value |
| --- | --- |
| Build pack | Dockerfile |
| Base directory | `/apps/server` |
| Dockerfile location | `/Dockerfile` |
| Ports exposes | `4000` |
| Port mappings | None (see [HTTPS in production](#https-in-production)) |
| Pre-deployment command | Empty: the image migrates when it starts (see [Migrations](#migrations)) |
| Health check | Path `/health`, port 4000, over HTTP |
| Network aliases | `janus-server`: the stable name the web app calls on the Docker network. Coolify names the container `<resource uuid>-<timestamp>`, a new name on every deploy, and Consistent container name would keep it but turn off rolling updates; the alias keeps them. The web app's resource must be on the same destination (see the web app's [Coolify settings](../web/README.md#coolify-settings)) |
| Environment variables | `DATABASE_URL={{environment.DATABASE_URL}}` (the shared variable), `SECRET_KEY_BASE`, `PHX_HOST`, `BOT_API_TOKEN`, `WEB_API_TOKEN` (see [API tokens](#api-tokens)); `POOL_SIZE` if needed |
| Watch paths | `apps/server/**` and `api/openapi.json`, one per line, as `node tools/deploy/src/main.ts watch-paths janus-server` prints them. Documentation only, since auto deploy is off: the release reads the same paths from `tools/deploy/src/services.ts` and warns when this setting differs |
| Auto deploy | Off: Coolify's own auto deploy builds every push, before CI has passed (see [Deployment](../../docs/design.md#deployment)). Releases come from CI's `release` job once every check passed on main ([tools/deploy](../../tools/deploy/README.md)). To deploy by hand, run `node tools/deploy/src/main.ts deploy-service janus-server`, which always forces the deploy: Coolify tags every image `:HEAD`, since it cannot read SHA-256 commit IDs, so a deploy without force runs the previous image again |

After a deploy, check the trust model against the real server. A request that claims it came over HTTP still gets HSTS, because Traefik overwrites the header with the real scheme, and a request that asks Traefik to drop the header is still redirected.

`janus-api.driky.lol` is proxied by Cloudflare, so a request to the hostname reaches Cloudflare's edge, which sets its own `X-Forwarded-Proto`, handles the `Connection` header itself and may redirect to HTTPS on its own. Checks through the hostname therefore test Cloudflare, not Traefik and the server. Run them through the hostname, as clients see it:

```bash
curl -i -H 'X-Forwarded-Proto: http' https://janus-api.driky.lol/api/ping
curl -i -H 'Connection: X-Forwarded-Proto' http://janus-api.driky.lol/api/ping
```

Then run the same checks against the origin, bypassing Cloudflare. `<origin ip>` is the public IP of the Coolify server (Servers in the Coolify dashboard); `--resolve` sends the request there while keeping the hostname for TLS and routing:

```bash
curl -i --resolve janus-api.driky.lol:443:<origin ip> -H 'X-Forwarded-Proto: http' https://janus-api.driky.lol/api/ping
curl -i --resolve janus-api.driky.lol:80:<origin ip> -H 'Connection: X-Forwarded-Proto' http://janus-api.driky.lol/api/ping
```

Each time, the first answers `200` with `strict-transport-security`; the second answers a redirect to `https://janus-api.driky.lol/api/ping`, never a `200` over plain HTTP. At the origin, the redirect comes from the server, or from Traefik when the resource redirects HTTP to HTTPS itself.

Finally, check that the server's port is not reachable from outside: on the Coolify server, `docker port <server container>` must print nothing, and from another machine `curl -m 5 http://<origin ip>:4000/health` must get no answer.

## API contract

Routes under `/api` form the HTTP API that the bot and the web app use. Each one declares its OpenAPI operation in its controller with `OpenApiSpex.ControllerSpecs`, and its request and response schemas live under `lib/server_web/schemas`. `ServerWeb.ApiSpec` collects the operations from the router, and `mix api.spec` writes the spec to [`api/openapi.json`](../../api/openapi.json) with sorted keys, so regenerating an unchanged spec produces no diff. `mix api.gen`, an alias in `mix.exs`, runs `compile --force`, `mix api.spec` and then `mix api.gen.clients` (`Mix.Tasks.Api.Gen.Clients`), which regenerates both clients in `packages/` from the spec; run it after any change to the API. `mix api.check`, another alias, runs `mix api.gen` and then `mix api.drift`, which fails if the spec or a generated client differs from the last commit; CI runs it to catch contract drift. The forced compile keeps an edit that Mix's change detection misses (same second, same file size) from producing a stale spec. Controller tests check responses against the spec with `OpenApiSpex.TestAssertions.assert_operation_response/2`. Schemas set `additionalProperties: false`, so a field the spec does not describe fails those tests.

`ServerWeb.ApiSpec` declares the `bearerAuth` security scheme and requires it at the top level of the document, and adds a `401` response with the shared `ErrorResponse` schema (`lib/server_web/schemas/error_response.ex`, the body `ServerWeb.ErrorJSON` renders) to every operation, so a new controller cannot leave either out; `test/server_web/api_spec_test.exs` checks every operation for both. It adds the other answers the `/api` pipelines give before any controller runs the same way, with the same schema: `406` to every operation, for an `Accept` header that takes none of the operation's formats (JSON, or `text/event-stream` for the event stream), and `413` to every operation that takes a request body, for a body over the parser's limit. The controller tests check the real `400`, `406` and `413` bodies against the spec (`ServerWeb.ConnCase.assert_error_body_described/4`), since `assert_operation_response/2` cannot see a response sent before the controller runs. The server serves no OpenAPI document over HTTP: the spec is only written to `api/openapi.json`.

`GET /api/ping` answers `200` with `{"message":"pong"}`, or `401` without a valid API token.

`GET /api/domain-events` (`streamDomainEvents`) streams the domain events as server-sent events (see [Event stream](#event-stream)).

`POST /api/persons/discord` (`resolveDiscordPerson`) resolves the Person behind a Discord account, registering one on first sight. Its JSON body holds `discord_user_id`, the account's snowflake as its decimal string (digits only, no leading zero, at most 2^64 - 1, the pattern `Server.Identity.Domain.DiscordUserId.pattern/0` spells), and `display_name`, 1 to 100 characters, used only to register a new Person. It may also hold `server`, the `DiscordServerContext` of the Discord server the member acts in: `discord_server_id`, the server's snowflake under the same rule (`Server.Identity.Domain.DiscordServerId.pattern/0`), and `administrator`, whether Discord grants the member the Administrator permission there (the server's owner included), as the bot read it from this interaction; it is absent when the member acts outside any server, as in a direct message. It answers `201` with `{"person_id": ..., "created": true, "roles": [...]}` when it registered the Person, and `200` with the same Person and `"created": false` once the account is linked; a Person's display name is not updated. `created` repeats the status for clients that do not see it, such as the generated Elixir client. `roles` lists the roles the Person holds in the Discord server they act in, as the Identity context's role check decides them, plain strings so that later roles can ship before the clients learn them, which ignore a role they do not know: `"server_admin"` when they hold admin rights there, and nothing when they do not or act outside any server. Admin rights are never stored, so each request's `server` decides them afresh. Only the bot reads Discord interactions, so only its API token may send `server`: any other client that sends one gets `403` with the `ErrorResponse`, whatever the `server` holds, even one the spec would refuse, while it may still resolve a Person without one. The Identity context trusts the Discord server it is given; the web layer enforces the rule, in the plug `ServerWeb.RequireBotForDiscordServer`, which runs before `CastAndValidate`, reads the raw body and stores nothing. Every controller whose request body carries a Discord server must plug it. A body the spec refuses, or a display name that is only whitespace sent to register a Person, gets `422` with a `ValidationErrorResponse`, one entry per refused field with its JSON pointer (`/display_name`) and why; for a refused Discord user ID that is the domain's rule in words (`DiscordUserId.rule/0`), not the spec's generated pattern, and for a refused Discord server ID, at `/server/discord_server_id`, `DiscordServerId.rule/0`. An account already linked gets its Person whatever display name comes with it, within the spec's length bounds. A body that is not JSON gets `400` with the `ErrorResponse`, and a body over 64 KB gets `413`. `open_api_spex`'s `CastAndValidate` checks the body against the spec, so the spec is the one description of the request.

Rolling back: the request refuses a field it does not describe, so a server rolled back past `server` answers every guild interaction of a bot that sends it with `422`, and the bot goes on without the Person. Roll the bot back first, then the server.

`PUT /api/discord-servers/{discord_server_id}/forum-channel` (`setForumChannel`) sets the forum channel the bot posts events in for a Discord server, replacing the one it had; the bot calls it from `/setup`, once it has locked the forum. The path holds the Discord server's ID, and the JSON body (`SetForumChannelRequest`) holds `forum_channel_id`, both snowflakes as decimal strings, checked with the patterns `DiscordServerId.pattern/0` and `ChannelId.pattern/0` spell, and the member who picked the forum as `resolveDiscordPerson` takes them: `discord_user_id`, `display_name` and `server`, the `DiscordServerContext`, the request's schema reusing `ResolveDiscordPersonRequest`'s fields and the `DiscordServerContext` component. `server` is required here, since setup only exists inside a Discord server. The plug `ServerWeb.RequireBotForDiscordServer` runs first, so any client but the bot gets `403` with the `ErrorResponse`. The controller then resolves the member's Person with `Server.Identity.resolve_discord_person/1`, registering one on first sight, and asks `Server.Identity.server_admin?/2` whether that actor is server admin of the Discord server in the path; a member who is not, and a `server` naming another Discord server than the path, get the same `403`, and nothing is saved. Only then does it call `Server.DiscordIntegration.set_forum_channel/1`, so neither context calls the other. It answers `200` with `{"discord_server_id": ..., "forum_channel_id": ...}`. A refused ID gets `422` with a `ValidationErrorResponse` naming it, `/forum_channel_id` for the body's, `/discord_server_id` for the path's and `/server/discord_server_id` for the member's server, with the domain's rule in words; so does an ID the pattern lets through with a final newline, which the domain refuses, and so do the Identity context's rules the spec cannot say, such as a new member's display name that is only whitespace. A body that is not JSON gets `400`, and a body over 64 KB gets `413`.

The body of an API request is parsed in the router, by `Plug.Parsers` in the `/api` scope's `:parse_body` pipeline, after the token check, not in the endpoint: a request without a valid token gets `401` whatever its body, even a malformed one, and the server never decodes the body of an anonymous request. It reads at most 64 KB (65,536 bytes) of a body, far below Plug.Parsers' default of 8 MB, since the largest body the API takes is a Discord user ID, a display name of at most 100 characters, a Discord server with its ID and one boolean and, for `setForumChannel`, a forum channel ID, well under 1 KB; a larger one gets `413`. Two side effects follow from parsing in the router. In `/api`, `accepts` runs before the params are parsed, so it reads only the `Accept` header and the `_format` query parameter does not choose the format. The `/` scope parses nothing, not even the query string, so `/health` gets no params, and a future route there that needs them must add a pipeline with `Plug.Parsers`. `/health` is an operations endpoint for the container health check, not part of the contract, and takes no token.

## Boundaries

The dependency direction is checked at compile time by [boundary](https://hex.pm/packages/boundary) (see [Code quality](../../docs/design.md#code-quality)). A call the rules below do not allow fails `mix compile`, and so `mix test`, the dev server's code reloader and CI: the `compile.boundary` alias in `mix.exs` passes `--warnings-as-errors` to the boundary compiler alone. A module that belongs to no boundary fails the same way.

| Boundary | Holds | May use |
| --- | --- | --- |
| `Server` | The bounded contexts, as sub-boundaries, and the platform modules (`Health`, `Release`) | Its own sub-boundaries' exports |
| `Server.Repo` | The Ecto repo; a sub-boundary that `Server` does not export | No other boundary |
| `Server.DomainEvents` | The outbox of domain events, `transact/2`, the in-process bus, and the outbox's read side, `Feed` (`list_after/2`, `subscribe/1`) (see [Domain events](#domain-events)); a sub-boundary of which `Server` exports only `Feed`, `Position` and `StoredEvent`, for the event stream in `ServerWeb`: the web layer reads the outbox but cannot record an event | `Server.Repo` |
| `Server.<Context>` | One bounded context: its root module is its public API, plus the modules it exports | What it lists in `deps`: `Server.Repo`, `Server.DomainEvents`, other contexts |
| `Server.<Context>.Domain` | Entities, value objects, domain events | Nothing outside itself, not even a library |
| `Server.<Context>.Application` | Use cases | `Domain` only |
| `Server.<Context>.Infrastructure` | Repositories, gateways, other adapters | `Domain`, `Application` and the context's `deps` |
| `ServerWeb` | Router, plugs such as `RequireApiToken`, controllers, JSON schemas, `ApiSpec`, and the `api.spec`, `api.gen.clients` and `api.drift` Mix tasks | `Server` and what it exports: each context's public API |
| `Server.Application` | The composition root that starts everything, and `Server.Application.DomainEventHandlers`, the list of in-process domain event handlers | `Server`, `ServerWeb`; it also names unexported modules to supervise or to wire as handlers (see below) |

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

### Identity

`Server.Identity` is the Identity and Access context, the first one: the Person aggregate (`Domain.Person`, with its `PersonId`, `DisplayName` and linked identities, a `DiscordAccount` for now), the use case that resolves the Person behind a Discord account (`Application.ResolveDiscordPerson`), and the role checks (`Domain.RoleCheck`), a domain service that every other context asks through this API. The use case also says who acts where, an `Domain.Actor`: the Person, acting outside any Discord server or in one `Domain.DiscordServerId`, with or without the admin rights Discord states there for this request, which are never stored; and the roles the role check gives that actor there. `Domain.Snowflake` holds the rule a Discord user ID and a Discord server ID share. Its root module's `resolve_discord_person/1` is what the web layer calls, and `server_admin?/2` is the role check a command gates on: whether an actor, as that call returns it, is server admin of a given Discord server, true only for admin rights in the Discord server they act in. It exports five domain types the web layer reads through the boundary: `Domain.Person` and `Domain.PersonId`, the types of the Person it returns, `Domain.Actor`, the actor it returns with them, which `server_admin?/2` takes, `Domain.DiscordUserId`, whose `pattern/0` the request schema checks a Discord user ID with and whose `rule/0` is the message of a 422 for one that breaks it, and `Domain.DiscordServerId`, the same for a Discord server ID, and the type of `server_admin?/2`'s server. Its tables live in the Postgres schema `identity`, which its migration creates: `identity.persons`, and `identity.discord_accounts`, keyed by the Discord user ID, with a check constraint that holds the domain's rule, as the API spec's pattern does (that pattern also lets a final newline through, which the domain then refuses with the same 422). A Person and their Discord account are written in one transaction. New PersonIds are UUIDv7s from the `uniq` library, made by the repository (`EctoPersonRepository.next_id/0`) before the Person is stored, never by Postgres. When two first interactions of the same member race, the Discord account's key decides: the second insert skips its row, its transaction rolls back, and it returns the Person the first one stored (`test/server/identity/concurrent_first_interactions_test.exs` runs that race against real Postgres).

### Discord Integration

`Server.DiscordIntegration` is the server's side of the Discord Integration context: what the bot needs remembered about each Discord server, since the bot holds no state of its own. It holds the Server settings aggregate (`Domain.ServerSettings`), one per Discord server, keyed by its `DiscordServerId`, which so far holds the server's forum channel, a `ChannelId`; the notice channel and the defaults for new events join it with the stories that use them; server admins are never stored, since the Identity and Access context reads admin rights afresh on every request. Both IDs are snowflakes as decimal strings: `Domain.Snowflake` holds that rule for the context, a copy of `Server.Identity.Domain.Snowflake`, since contexts share no domain types: `Server.DiscordIntegration` keeps its own `DiscordServerId` and `ChannelId`, apart from Identity's `DiscordServerId`. The use case `Application.SetForumChannel` checks the two IDs and saves the settings; its root module's `set_forum_channel/1` is what the web layer calls, and it exports `Domain.ServerSettings`, `Domain.DiscordServerId` and `Domain.ChannelId`, the types of the settings it returns, whose `pattern/0` the API spec checks the IDs with and whose `rule/0` is the message of a 422 for one that breaks it. Its table lives in the Postgres schema `discord_integration`, which its migration creates: `discord_integration.server_settings`, keyed by the Discord server ID, with check constraints that hold the snowflake rule on both IDs. Saving is one `INSERT ... ON CONFLICT DO UPDATE` on that key, so setting a server's forum channel again replaces it, and two setups of one server at once both succeed and leave one row, the one committed last (`test/server/discord_integration/concurrent_setups_test.exs`). Who may set it is not checked in this context, which never calls `Server.Identity`: the web layer orchestrates the two, resolving the member who picked the forum with `Server.Identity.resolve_discord_person/1` and asking `Server.Identity.server_admin?/2` whether they are server admin of the Discord server in the path before it calls `set_forum_channel/1` (see `setForumChannel` above). Only the bot's API token may state the Discord server and admin rights the role check reads. On the bot's side, Discord shows `/setup` by default to members with Administrator only, a default a server admin can widen under Server Settings > Integrations, so the bot checks the admin rights it read too before it locks the forum. It records no domain event yet, since nothing consumes one.

## Domain events

A command records its domain events in the outbox table `domain_events.outbox`, in the same transaction as its state change (see [Architecture](../../docs/design.md#architecture)). The outbox is the durable record: the event stream the bot reads serves its rows in the order of the transactions that recorded them (see [Event stream](#event-stream)). For a context `Planning`:

- **Depend on it:** list `Server.DomainEvents` in the context root's `deps`, beside `Server.Repo`. Only the Infrastructure layer inherits it.
- **Run the command:** in the Infrastructure layer, pass the command's work to `Server.DomainEvents.transact/2`. The work writes the state change and returns `{:ok, result, events}`, the events being those the aggregate recorded, or `{:error, reason}` to roll back. `transact/2` appends one outbox row per event, commits, dispatches the events to the in-process handlers and returns `{:ok, result, published}`, where each `Server.DomainEvents.Published` carries the event with its `transaction_id` and `sequence` (its position in the outbox), `event_id` (a UUIDv7), `type` and `occurred_at`. It raises when called inside another transaction, which could still roll back after the handlers ran.
- **Map each event to its row:** implement `Server.DomainEvents.Contract` in the Infrastructure layer, since a Domain layer depends on nothing. `type/1` is the event's name on the wire, PascalCase in the past tense; `payload/1` is a map of IDs and plain values that encodes to a JSON object. An event with no implementation raises, and its command rolls back.

  ```elixir
  defimpl Server.DomainEvents.Contract, for: Server.Planning.Domain.EventCancelled do
    # Filed under the context's Infrastructure layer, not Server.DomainEvents.
    use Boundary, classify_to: Server.Planning.Infrastructure

    def type(_event), do: "EventCancelled"
    def payload(event), do: %{event_id: event.event_id.value, reason: event.reason}
  end
  ```

- **React in process, best effort:** write a `Server.DomainEvents.Handler` module in the Infrastructure layer and list it, with a name and the `:best_effort` marker, in `Server.Application.DomainEventHandlers`, under the event's module; the bus refuses to start if the module does not export `handle/1`. Handlers run after the commit, each in its own task, up to the bus's `:max_concurrency` at once (half the Repo's pool size by default, so 5 with the default pool of 10, leaving connections for requests); the others wait for a slot. The command waits for them: each handler may run for the bus's timeout (5 seconds by default) from its own start, so a dispatch of `n` deliveries takes at most `ceil(n / max_concurrency)` timeouts. The command waits that long plus a grace (1 second by default) at most; past it, the command returns and the dispatch is logged and counted as failed, while the dispatcher carries on and still reports its own failures. The timeout, `:max_concurrency` and grace must be positive integers, so this bound always holds. Only `:ok` is success. A failure (raise, throw, exit, `{:error, reason}`, any other return, or timeout) never fails the command: it is logged with the handler's name, the event's type, ID and position (`at position 742-18`, written as the bot's log lines write it, so a line of one matches a line of the other), and counted by the `server.domain_events.handler.failure.count` metric, whose telemetry metadata carries the position as `transaction_id` and `sequence`. A dispatch that cannot run at all (the bus's task supervisor is down) does not fail the command either: it is logged with every event it could not deliver and counted by `server.domain_events.dispatch.failure.count`.
- **Know what best effort means:** the outbox row is the durable record, a handler is not. If the node dies between the commit and the end of the dispatch, unfinished handlers never run and nothing logs it. If the command's own process is killed during the dispatch, the dispatch carries on without it, still bounded by the timeout and still logging failures, but the command never learns the outcome. So an effect that must survive a crash is not a handler: it reads the outbox.

Appends take no lock, so commands that record events never wait on each other. Each row records the ID of the top-level transaction that wrote it (`transaction_id`, the column default `pg_current_xact_id()`), and its `sequence` orders the rows of one transaction. Readers read the outbox in `(transaction_id, sequence)` order, and only the rows of transactions that have ended, so a reader that resumes from its position never skips an event (see [Event stream](#event-stream)). Never set `transaction_id` by hand, in a migration or backfill included: a row given another transaction's ID can land behind a position a reader has passed. A rolled-back append leaves a gap in the sequence numbers; readers must not wait for it.

**Restored databases:** backups are `pg_dump` dumps, and a restore into a new Postgres cluster keeps the old cluster's transaction IDs on the outbox rows, while the new cluster's start low again. `Server.DomainEvents.adopt_restored_rows/0` moves every row into transaction 0, in one statement, when any row's transaction ID is one this database has not handed out yet: the restored rows keep their order by sequence and come before anything recorded since, and a warning names how many rows moved. It changes nothing otherwise, so `Server.Release.migrate/0` runs it after the migrations, at every start of the image (see [Migrations](#migrations)). A restore done any other way, such as a development `mix ecto` flow, needs it run by hand: `mix run -e "Server.DomainEvents.adopt_restored_rows()"`, or `bin/server eval "Server.DomainEvents.adopt_restored_rows()"` in a release.

**After a restore, restart the bot.** A restarted bot reads the outbox from the start, which is always safe. The fold is what makes a restored outbox readable at all, and the `400` for a position of another database (see [Event stream](#event-stream)) catches the case it can see, but neither replaces the restart. The fold reorders the restored history against every position the old database handed out with a transaction ID above 0, so a bot that kept such a position, and is not refused, skips the restored rows it had not read yet. And transaction IDs cannot always tell databases apart: a position of the old cluster passes for this one's as soon as this one's IDs reach it, and a point-in-time restore of the same cluster rewinds the IDs and keeps the cluster's identity, so nothing at all shows that the history changed under the bot.

**Testing a context that records events:** recording events takes no lock, so tests that record events run side by side in `async: true` modules, and a test that has recorded events may wait on another test that records some. Under the SQL sandbox each test runs in one transaction, whose rows are past no horizon until it ends; `Server.DomainEvents.Feed` also reads the rows of the reading transaction itself, so a test reads back the events it recorded. A test that commits for real (`Ecto.Adapters.SQL.Sandbox.unboxed_run/2`, as `test/server/domain_events_commit_test.exs` does) and then reads the outbox must be `async: false`: ExUnit runs those after the async tests, so no other test's open transaction holds back the rows it waits for.

### Event stream

`GET /api/domain-events` (`streamDomainEvents`) serves the outbox as server-sent events, on a connection held open until the client goes; the bot is its client. It takes the API token like every route under `/api`, and answers only a request whose `Accept` header takes `text/event-stream` (or anything): the router's `:event_stream` pipeline runs `accepts` on the format `event-stream`, which `config/config.exs` registers with MIME, after the token check, so a request without a token gets `401` and one that takes only JSON gets `406`. It reads no body.

- **Messages:** the stream starts with `retry: 3000`. Each event is then one message, `id: <position>` and `data: <DomainEvent envelope as JSON>`, without an `event` field, in the outbox's reading order and once per connection. The position is one opaque token, `<transaction_id>-<sequence>` in decimal digits (`742-18`; the rows recorded before transaction IDs were stored, and restored rows, are in transaction 0, `0-5`), written and read by `ServerWeb.StreamPosition` only; a client sends it back unparsed. The envelope's `type`, `id`, `occurred_at` and `data` are the outbox row's type, event ID, time (ISO 8601, UTC) and payload. A message with an `id` and no `data` carries no event: it only moves the client's `Last-Event-ID` (see Unknown types), and an SSE client dispatches nothing for it.
- **Resume:** the `Last-Event-ID` header is the position to resume after: only rows past it are sent. Without it, or with it empty (some SSE libraries send it empty on their first connect, and an empty last event ID is no position in the SSE model), the stream starts from the beginning of the outbox, since the bot may restart without a stored position and replaying beats losing events. A bare sequence of decimal digits, the `id` an earlier server sent to a bot not yet redeployed (the server deploys first), is read as that sequence in transaction 0: every row older than transaction IDs is there in its old order, and every row recorded since has a higher transaction ID, so the bot misses nothing and at worst sees again the events recorded since the migration, which it deduplicates on their envelope ID. Anything else (other characters, a transaction ID past 18446744073709551615, a sequence past 9223372036854775807, or the header twice) gets `400` with an `ErrorResponse`, naming the accepted forms, before anything is streamed. So does a position of another database, one whose transaction ID this database has not handed out yet (`Server.DomainEvents.Feed.foreign?/1`: at or above the current snapshot's `xmax`), as after a restore into a new Postgres cluster: served, it would hear nothing until this database's IDs pass it, possibly millions of transactions later, while the bot answers a `400` by reading from the start. It is a safety net, not restore detection: it misses a position this database's IDs have already reached and every point-in-time restore, so the operator restarts the bot after a restore (see [Domain events](#domain-events)). A position in transaction 0, such as the start or a bare sequence, is never another database's, so it is not checked and costs no query. That check reads the database: when it is away for a moment (a retryable error, see Reading) the stream is served with a warning, as the safe default, since the stream waits for the database anyway and the client's next reconnect checks again. A position past the outbox's last position that is not another database's is still served, since the outbox catches up, but the stream logs a warning naming both positions, so a quiet stream has a visible cause.
- **Reading:** `ServerWeb.DomainEventStream` reads with `Server.DomainEvents.Feed.list_after/2`, in `(transaction_id, sequence)` order, 100 rows at a time until a batch comes back short, so a backlog is never loaded whole and no database connection is held between reads. It reads when it starts, whenever a command wakes it, and every poll interval (5 seconds) without a wake-up. `Server.DomainEvents.transact/2` broadcasts the wake-up on `Server.PubSub` through `Server.DomainEvents.Announcer` once a command that recorded events has committed (`Feed.subscribe/1` subscribes to it through the same module, so the topic is spelt in one place). `Server` exports only `Feed`, `Position` and `StoredEvent` to the web layer, so it reads the outbox and listens for wake-ups but can neither record an event nor send a wake-up. The wake-up is best effort: a failure to send it never fails the committed command, and is logged with the events it was for and counted by `server.domain_events.wake.failure.count`. The poll is what makes the stream durable: the wake-up reaches only the nodes connected to the one that committed (Phoenix.PubSub broadcasts to connected nodes), and after a restart of the PubSub an open stream stays unsubscribed (the registry loses its subscriptions) and relies on the poll alone, up to 5 seconds late, until its client reconnects. The poll covers all of these. The stream subscribes before its first read, so a commit in between still wakes it, and handles the wake-ups queued behind one with that one read. A read that fails because the database is away for a moment (`Server.DomainEvents.Feed.retryable?/1`: a `DBConnection.ConnectionError`, such as a pool checkout timing out, or a `Postgrex.Error` of SQLSTATE class 08 or `admin_shutdown`, `crash_shutdown`, `cannot_connect_now`, as when Postgres restarts) logs a warning without any payload and leaves the stream open: keep-alives go on, so the client sees a healthy connection, and the next poll reads again from the same position. The warning comes once per failed read, so once per poll and per wake-up for as long as the database is away, for each open stream. A read that fails for any other reason (a migration renamed the outbox, the role lost its grant) would fail every time: the stream raises, so the request ends with the error and its stack trace in the log, and the client reconnects, rather than keep a stream open that looks healthy and sends nothing.
- **The visibility horizon:** `list_after/2` only returns rows whose transaction ID is below the `xmin` of the reading statement's own snapshot, so rows of transactions that have ended; any transaction that can still commit has an ID at or above it, so above every position already served, and `xmin` never goes down, so a reader that resumes from its position never skips a row. The horizon is computed in the same statement as the read, so the two agree. It adds latency, never loss: a row is held back while any older transaction that wrote anything is still open, anywhere on the Postgres cluster (any database on it), so a long transaction delays the stream for as long as it stays open, and a wake-up from a commit can find nothing new; the 5 second poll picks the rows up once the older transaction has ended. The server must read the outbox from the primary: a replica's snapshot does not give the primary's horizon.
- **Held back by the horizon:** a transaction left open holds every stream back for as long as it stays open, while the stream keeps sending keep-alives and looks healthy: a session idle in a transaction (a forgotten `psql` `BEGIN`), a prepared transaction never committed nor rolled back (it survives restarts, and holds the stream back until someone ends it with `COMMIT PREPARED` or `ROLLBACK PREPARED`; see `pg_prepared_xacts`), a long `CREATE INDEX CONCURRENTLY` or `ANALYZE`, or another application's database on the same Postgres. Each read also says whether committed rows past the stream's position wait behind the horizon, in the same statement (one more probe of the `(transaction_id, sequence)` index, no extra query). When the stream has been held back for 30 seconds (`:held_back_warning_after`), it logs one warning per stall, `domain event stream after position 742-18 has been held back for 30012 ms by the visibility horizon, transaction 9001: ...`, naming its position, the horizon's transaction ID and how long, and emits `[:server, :domain_events, :stream, :held_back]`, counted by `server.domain_events.stream.held_back.count`. Once a read finds nothing held back any more, it logs at info how long the stall lasted. `pg_stat_activity` (its `backend_xid` and `backend_xmin`) shows the session that holds it. Setting `idle_in_transaction_session_timeout` on the database's roles (for example `ALTER ROLE ... SET idle_in_transaction_session_timeout = '5min'`) ends sessions left idle in a transaction; nothing ends a prepared transaction but an operator.
- **Unknown types:** a row whose type has no variant in `ServerWeb.Schemas.DomainEvent` (`DomainEvent.types/0`) is not sent: a warning names its event ID, position and type, never its payload, and the stream moves past it. When the last rows of a batch were skipped, it then sends `id: <position>` with no `data`, the last skipped position: the client's `Last-Event-ID` moves past them, so a reconnect does not read them and warn about them again. Such a row is therefore skipped for good: a later deploy that adds its variant does not deliver it to a client that already resumed past it. A context must add an event's `DomainEvent` variant before, or in the same deploy as, the code that records it. A client, for its part, skips the `DomainEvent` variants newer than its generated code.
- **End:** when nothing was sent for the keep-alive interval (15 seconds), the stream sends the comment `: keep-alive`, which clients ignore. The interval counts from the last write only: wake-ups whose reads send nothing (rows with no variant) do not hold it back. Only a write tells the stream that its client has gone; the write fails, the stream logs one line at info and the request ends, with no crash report (Bandit leaves client closures out of its log by default).
- **Shutdown:** Bandit runs an HTTP/1.1 request in Thousand Island's connection process, which traps exits (Thousand Island documents this, so that connections can finish at shutdown). When the server stops (a deploy), the stream receives the supervisor's `{:EXIT, _, :shutdown}`, logs one line at info, ends its response and puts the message back, so the connection process stops as asked once the request returns. It does the same for an exit of that supervisor, its parent (read once with `Process.info(self(), :parent)`), with any other reason, a crash or `:killed`, rather than run on with no supervisor. The exits of the other processes linked to the connection process (the socket's port, the PubSub registry partition its subscription registered with) say nothing about the server: the stream drops them and goes on. A deploy is therefore not held for Thousand Island's `shutdown_timeout` (15 seconds) by an open stream, and the bot reconnects with its `Last-Event-ID` to the new container. Over HTTP/2 the request runs in a stream process linked to the connection process, which ends with it.
- **Timings:** the poll and keep-alive intervals, and the held-back warning's threshold, are options of `ServerWeb.DomainEventStream.serve/3`, read from `config :janus_server, ServerWeb.DomainEventStream`; `config/test.exs` shortens the intervals.

Its tests: `test/server_web/domain_event_stream_test.exs` runs the stream in a task on a conn whose adapter, `ServerWeb.ChunkSpy`, reports each chunk to the test and can fail writes as a closed connection would; `test/server_web/domain_event_stream_http_test.exs` serves the endpoint with Bandit on a free port and reads the chunked response over a real TCP connection (`ServerWeb.SseClient`), in shared sandbox mode, since the request runs in a process of the server's own. `Phoenix.ConnTest` covers the `401`, `406` and `400`, which answer before the stream starts.

#### Proxies and timeouts

Nothing between the bot and the server may buffer, compress or time out the stream:

- **Response headers:** `content-type: text/event-stream`, `cache-control: no-cache, no-transform` and `x-accel-buffering: no`. `no-transform` is also what keeps Bandit from compressing the stream: Bandit compresses a chunked response for a client that prefers `deflate` unless the response says `no-transform`, and a compressed stream would hold messages back.
- **Bandit and Thousand Island:** their timeouts are read timeouts (`read_timeout`, 60 seconds by default, applies while a request is read) and Thousand Island's `send_timeout` (30 seconds for one write that cannot complete). Neither applies while the stream waits between writes, so an idle stream is not cut.
- **Noticing a gone client:** a client that closed its connection (the peer sent FIN or RST) makes the next write, or the one after, fail, which ends the stream. A peer that vanished silently (its host gone, a NAT entry dropped) is noticed much later: writes land in the kernel's send buffer, which a keep-alive of a few bytes every 15 seconds takes a very long time to fill, so `send_timeout` hardly ever fires, and the connection only fails once TCP gives up retransmitting, about 15 minutes with Linux defaults (`net.ipv4.tcp_retries2`). Until then the stream stays open and polls the outbox every 5 seconds; no TCP keepalive tuning is applied.
- **The bot's path:** the bot calls `http://janus-server:4000` on the Docker network, so its stream goes through neither Traefik nor Cloudflare.
- **Through Coolify's Traefik** (a client that calls `https://janus-api.driky.lol`): the entry point's `respondingTimeouts` default to `readTimeout` 60 seconds, which covers reading the request only, `writeTimeout` 0 (no limit on writing the response) and `idleTimeout` 180 seconds, between requests on a kept-alive connection; the servers transport's `forwardingTimeouts` default to `responseHeaderTimeout` 0 and a `readTimeout` of 0 between two reads from the server ([entry points](https://doc.traefik.io/traefik/reference/install-configuration/entrypoints/), [servers transport](https://doc.traefik.io/traefik/reference/routing-configuration/http/load-balancing/serverstransport/)). So the defaults never cut the stream. A `writeTimeout` set on the entry point would cut every stream at that age, and a servers transport `readTimeout` must stay above the 15 second keep-alive. Cloudflare, which proxies the hostname, closes a connection that sends nothing for 100 seconds; the keep-alive stays well under that.

Setup steps are in the root [README](../../README.md#server).
