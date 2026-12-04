# api

Holds `openapi.json`, the single contract between the server and both clients. The server generates it with `open_api_spex`, and it is committed so that a change to the contract shows up in review. Never edit it by hand.

Regenerate it from `apps/server` with `mix api.gen`, which also regenerates both clients in `packages/` (see [API clients](../README.md#api-clients)); `mix api.spec` writes the spec alone. The output is deterministic: keys are sorted at every level, the JSON is indented and ends with a newline, so regenerating an unchanged spec produces no diff. CI relies on that: it runs `mix api.check`, which regenerates the spec and both clients and fails if any of them differs from the commit.

The document declares OpenAPI 3.0.0, the version `open_api_spex` 3.22.4 emits; see [Stack](../docs/design.md#stack).
