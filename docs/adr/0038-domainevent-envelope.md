# 0038. Domain events travel in a `DomainEvent` envelope that carries IDs and plain facts only

Date: 2026-12-05 · Status: Accepted

## Context

The domain event stream is typed in the OpenAPI spec as a `oneOf` ([ADR 0021](0021-server-sent-events-from-the-outbox.md)), so both clients receive typed domain events covered by the drift check (#27). `Event` already names the gathering being planned.

## Decision

The `oneOf` is the `DomainEvent` schema (not `Event`). Every variant has `type`, the discriminator, equal to the schema's name; `id`, the domain event's UUID, which consumers deduplicate on; `occurred_at`; and `data`, the domain event's own payload schema. Payloads carry IDs and plain facts only, so consumers reload what they need. The stream position is a transport detail, sent as the SSE `id`, and stays out of the envelope.

Metadata with a nested `data` was chosen over a flat envelope: an outbox row's type, ID, time and payload map onto it field for field, with no key collisions (#27). Keeping the position out keeps the contract from being tied to SSE (#27).

Two fields joined the envelope on 2026-12-11. With the frozen Events, a variant about an Event has `event_id` at envelope level, so a consumer groups one Event's stream messages without reading payloads (#153, commit 0b8bbf93). With the Event version, it also has `event_version`, so a consumer tells their order ([ADR 0056](0056-event-version.md), #169, commit 4c563f60). A variant about no Event has neither field at all, rather than ones that may be null on every variant (#153).

## Consequences

- Consumers redraw current state rather than trust a payload's snapshot.
- A consumer groups and orders one Event's stream messages without reading payloads ([ADR 0056](0056-event-version.md)).
- Each new field required on the envelope is a contract change an older bot refuses, so rolling the server back past it goes bot first ([ADR 0024](0024-deploy-the-server-before-its-clients.md), `apps/server/README.md`).
