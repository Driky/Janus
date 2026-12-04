# api

Holds `openapi.json`, the single contract between the server and both clients. The server generates it with `open_api_spex`, and it is committed so that a change to the contract shows up in review. Never edit it by hand.

Regenerate it from `apps/server` with `mix api.spec` (see the [server setup](../README.md#server)). The output is deterministic: keys are sorted at every level, the JSON is indented and ends with a newline, so regenerating an unchanged spec produces no diff.

The document declares OpenAPI 3.0.0, the version `open_api_spex` 3.22.4 emits; see [Stack](../docs/design.md#stack).
