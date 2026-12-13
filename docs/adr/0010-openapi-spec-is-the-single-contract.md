# 0010. The server's OpenAPI spec is the single contract, and both clients are generated from it

Date: 2026-12-03 · Status: Accepted

## Context

Two clients, in two languages, call one server. Hand-written clients drift from the server.

## Decision

The server's OpenAPI spec, written with `open_api_spex`, is the single contract: every request, response and error schema is typed, the spec is written to `api/openapi.json` and committed, the Elixir client is generated with `oapi_generator` and the TypeScript client with `openapi-typescript` and `openapi-fetch`. `mix api.gen` regenerates the spec and both clients in one step, and nothing merges if the spec and the clients disagree: the contract drift check regenerates them and fails if `git diff` shows any change.

## Consequences

- Controller tests validate responses against the spec, so the server never returns what the spec does not describe.
- `open_api_spex` emits OpenAPI 3.0.0, so 3.1 features are not available. The first design said OpenAPI 3.1 and asked to confirm it (commit c5f68d86); the `/ping` story found 3.0.0 and kept that label rather than call 3.0 schemas 3.1 (#12, commit 00fdf74e).
- The spec is written by the server's own `mix api.spec` task rather than `open_api_spex`'s, which leaves key order arbitrary past 32 paths or schemas and emits `x-struct` extensions naming Elixir modules, so a module rename would show as contract drift (#12).
- The drift check compares only what `mix api.gen` writes (the spec and the generated clients) with the last commit, a staged change or a new uncommitted file included, which a plain `git diff` would miss; changes elsewhere in the tree are ignored, so it runs on a working tree with other work in progress (#25, `Mix.Tasks.Api.Drift`).
- The domain event stream is described in the same spec ([ADR 0021](0021-server-sent-events-from-the-outbox.md)).
