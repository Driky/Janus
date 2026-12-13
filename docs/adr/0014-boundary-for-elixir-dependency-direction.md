# 0014. The `boundary` library enforces dependency direction in Elixir at compile time

Date: 2026-12-03 · Status: Accepted

## Context

A modular monolith ([ADR 0005](0005-modular-monolith-with-outbox-domain-events.md)) keeps its modules apart only if wrong-way calls are caught.

## Decision

The `boundary` library, checked at compile time. Each bounded context declares `Domain`, `Application` and `Infrastructure` boundaries; `Domain` lists no dependencies, `Application` may use `Domain` only, `Infrastructure` and the Phoenix web layer may use both. A call across contexts must go through the target context's public API.

## Consequences

- A wrong-way call fails compilation, locally and in CI. `boundary` has no setting of its own for this and fails only with `--warnings-as-errors`, so a `compile.boundary` alias passes that flag to the boundary compiler alone; relying on CI's `mix compile --warnings-as-errors` was rejected, since a plain local `mix compile` would then only warn (#14, commit d77842a2).
- `Domain` and `Application` are strict boundaries, so they cannot call `Logger` or any other library not listed down the chain; relaxed layers were rejected because they inherit the context's dependencies, and "Application may use Domain only" would not hold (#14).
- The bot gets the same three layers, as the Discord Integration context (#14, commit 2086678d). The generated `packages/client_ex` has no boundary (#14).
- `boundary` checks only modules it saw compiled, so a build made before it was added (an older checkout, a restored CI cache) is rebuilt once, a workaround that depends on `boundary`'s internal manifest name (#14, commit 2a124b1e).
- Alias checks are off, so composition roots (`Server.Application`, `Bot.Application`) may name modules their boundaries do not export, to supervise them; only composition roots may do so (#14).
