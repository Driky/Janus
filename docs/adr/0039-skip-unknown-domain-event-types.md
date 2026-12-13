# 0039. Clients skip domain event types and roles they do not know

Date: 2026-12-05 · Status: Accepted

## Context

The server deploys before the bot ([ADR 0024](0024-deploy-the-server-before-its-clients.md)), so it can send a domain event type the bot does not know yet, and a new type must not break an older bot (#27). The same holds for a new role in the `roles` of a resolved Person (#49).

## Decision

A client skips a domain event type it does not know yet; the Elixir client reports it as `:unknown_event_type` instead of failing the stream. A client also ignores a role it does not know, so a new role can ship server first. The server never sends an outbox row whose type has no `DomainEvent` variant, and moves the client's position past it: after skipped rows the stream sends an `id` with no data, so the client's `Last-Event-ID` moves past them.

`roles` is therefore an array of plain strings, not an enum, since the generated client refuses an enum value it does not know, so a new role in an enum would break every bot not yet redeployed (#49). Its cost is a TypeScript type of `string[]` rather than a union of known values (#49).

Rejected for a row with no variant (#43):

- Sending it anyway: it breaks the contract, under which only types with a variant go on the wire (#27).
- Refusing such types when appending to the outbox: it couples the outbox to the web schemas and forbids domain events kept internal to the server.

## Consequences

- Such a row is skipped for good, with a warning, so the stream does not stall on it: adding the variant in a later deploy does not deliver it to a client that already resumed past it. A context therefore adds a domain event's variant before, or in the same deploy as, the code that records it (#43).
- `Janus.Client.DomainEvents.decode/1` is a tolerant reader: fields it does not declare are ignored, while the server's schemas are closed and stricter (#27).
- Participation statuses are a closed enum, unlike types and roles, so a new one is a contract change the bot must decode first; the read that suggests events kept the closed enum of the personal event view on purpose (#82). Since the server deploys first, a bot that does not know a status the server gives answers Details with "the server refused" until it is redeployed.
