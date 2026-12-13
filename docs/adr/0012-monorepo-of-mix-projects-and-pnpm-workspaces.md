# 0012. One monorepo: separate Mix projects linked by path, pnpm workspaces driven by Vite+

Date: 2026-12-03 · Status: Accepted

## Context

The server, the bot, the web app, the spec and both generated clients change together.

## Decision

Everything lives in one repository (`apps/server`, `apps/bot`, `apps/web`, `api/openapi.json`, `packages/client_ex`, `packages/client_ts`). Elixir apps are separate Mix projects linked by path dependencies; TypeScript uses pnpm workspaces driven by Vite+ (`vp install`, `vp run` for cached, dependency-aware tasks, `vp env` to pin Node). `mise.toml` pins Erlang and Elixir, and `compose.yaml` runs a local Postgres.

## Consequences

- A contract change and both clients ship in one commit.
- `packages/client_ex` is a Mix project the bot takes as a path dependency, with `oapi_generator` as a dev-only dependency of the package itself, since that generator's own Mix task is also named `api.gen` (commit 3e597cd9, #17). The path dependency is covered by neither the CI cache key nor Dialyxir's PLT hash, so the bot's PLT check is forced to see a change to the client (commit c6733cdc).
- Every app's checks run on every push and in CI, with no path filters, since the generated clients tie the apps together (#11, #26).
- Each Dockerfile builds only its own app and the generated client it uses ([ADR 0022](0022-deploy-with-self-hosted-coolify.md)).
