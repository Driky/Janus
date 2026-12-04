# apps/server

The Phoenix application: the modular monolith with one context per bounded context, the scheduler and the HTTP API. It writes the OpenAPI spec to `api/openapi.json`. See [Stack](../../docs/design.md#stack) and [Architecture](../../docs/design.md#architecture).

It is an HTTP API only: the web UI is the SvelteKit app in `apps/web`, so there are no HTML views, assets, LiveView, sessions or mailer here.

## Names

- OTP application: `janus_server` (the Phoenix generator reserves `server`).
- Modules: `Server` for the core, `ServerWeb` for the router and controllers.
- Release: `server`, so the start script is `bin/server` and migrations run with `bin/server eval "Server.Release.migrate()"`. Start it with `PHX_SERVER=true bin/server start` to serve HTTP.

## Health

`GET /health` runs `SELECT 1` against the database. It answers `200` with `{"status":"ok"}` when the query succeeds, and `503` with `{"status":"unavailable"}` when it fails, so the container health check marks an instance that cannot reach Postgres as unhealthy. Production reads `DATABASE_URL`, `SECRET_KEY_BASE` and `PHX_HOST` from the environment (see `config/runtime.exs`).

Setup steps are in the root [README](../../README.md#server).
