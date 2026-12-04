# apps/server

The Phoenix application: the modular monolith with one context per bounded context, the scheduler and the HTTP API. It writes the OpenAPI spec to `api/openapi.json`. See [Stack](../../docs/design.md#stack) and [Architecture](../../docs/design.md#architecture).

It is an HTTP API only: the web UI is the SvelteKit app in `apps/web`, so there are no HTML views, assets, LiveView, sessions or mailer here.

## Names

- OTP application: `janus_server` (the Phoenix generator reserves `server`).
- Modules: `Server` for the core, `ServerWeb` for the router and controllers.
- Release: `server`, so the start script is `bin/server` and migrations run with `bin/server eval "Server.Release.migrate()"`. Start it with `PHX_SERVER=true bin/server start` to serve HTTP.

## Health

`GET /health` runs `SELECT 1` against the database. It answers `200` with `{"status":"ok"}` when the query succeeds, and `503` with `{"status":"unavailable"}` when it fails, so the container health check marks an instance that cannot reach Postgres as unhealthy. Production reads `DATABASE_URL`, `SECRET_KEY_BASE` and `PHX_HOST` from the environment (see `config/runtime.exs`).

## API contract

Routes under `/api` form the HTTP API that the bot and the web app use. Each one declares its OpenAPI operation in its controller with `OpenApiSpex.ControllerSpecs`, and its request and response schemas live under `lib/server_web/schemas`. `ServerWeb.ApiSpec` collects the operations from the router, and `mix api.spec` writes the spec to [`api/openapi.json`](../../api/openapi.json) with sorted keys, so regenerating an unchanged spec produces no diff. `mix api.gen`, an alias in `mix.exs`, runs `compile --force`, `mix api.spec` and then `mix api.gen.clients` (`Mix.Tasks.Api.Gen.Clients`), which regenerates both clients in `packages/` from the spec; run it after any change to the API. `mix api.check`, another alias, runs `mix api.gen` and then `mix api.drift`, which fails if the spec or a generated client differs from the last commit; CI runs it to catch contract drift. The forced compile keeps an edit that Mix's change detection misses (same second, same file size) from producing a stale spec. Controller tests check responses against the spec with `OpenApiSpex.TestAssertions.assert_operation_response/2`. Schemas set `additionalProperties: false`, so a field the spec does not describe fails those tests.

`GET /api/ping` answers `200` with `{"message":"pong"}`. `/health` is an operations endpoint for the container health check, not part of the contract.

Setup steps are in the root [README](../../README.md#server).
