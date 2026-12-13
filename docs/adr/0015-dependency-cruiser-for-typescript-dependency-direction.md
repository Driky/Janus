# 0015. `dependency-cruiser` enforces dependency direction in the web app

Date: 2026-12-03 · Status: Accepted

## Context

The web app has the same layering concern as the server ([ADR 0014](0014-boundary-for-elixir-dependency-direction.md)).

## Decision

`dependency-cruiser` rules in `apps/web`: `src/lib/domain` imports nothing outside itself, only `src/lib/api` imports the generated client, routes never import infrastructure directly.

## Consequences

- The rules run in the pre-push gate and CI.
- "Infrastructure" for routes means the generated client, `openapi-fetch`, `src/lib/infrastructure` and every Node.js built-in; `#lib/server` and `$env/*` are allowed, since server load functions use them (#9, commit 2119cb98).
- Type-only imports count, since a route importing generated wire types still couples the UI to the client (#9). The Svelte compiler erases them from `.svelte` files before `dependency-cruiser` reads them, so Oxlint's `no-restricted-imports` repeats the client and infrastructure rules for `.svelte` files in `vp check`, two copies to keep in step (#9, commit 2119cb98).
- An import that does not resolve fails too, so it cannot slip past the rules (commit 2119cb98).
