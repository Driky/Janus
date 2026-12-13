# 0005. Build a modular monolith whose modules talk through domain events backed by an outbox

Date: 2026-12-03 · Status: Accepted

## Context

The domain splits into six bounded contexts: three core ones that hold the rules, and three supporting ones that translate, identify and notify. They must stay separate in the code, and a domain event must never be lost, nor published for a change that was rolled back (#15).

## Decision

The server is a modular monolith: one module per bounded context, talking through in-process domain events backed by an outbox table. A command's state change and its domain events commit in one transaction. Storage is one relational database with one schema per module, named after it, which the module's own migration creates.

## Consequences

- Module boundaries are enforced in the code rather than by the network ([ADR 0014](0014-boundary-for-elixir-dependency-direction.md)).
- In-process handlers run once the command has committed and are best effort: a node that dies between the commit and the dispatch loses them. Durable readers read the outbox instead (#15), and an effect that must survive a crash is driven from stored state or reads the outbox ([ADR 0063](0063-server-drives-effects-from-stored-state.md)).
- The outbox is also what feeds the bot's domain event stream ([ADR 0021](0021-server-sent-events-from-the-outbox.md)).
- One schema per module had no story of its own when the issues were cut; it was flagged as a slicing gap (#148), and each module built since creates its own (`identity`, `discord_integration`, `event_planning`).
