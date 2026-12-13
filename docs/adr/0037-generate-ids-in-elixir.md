# 0037. PersonIds and EventIds are made in Elixir, never asked of Postgres

Date: 2026-12-05 · Status: Accepted

## Context

UUIDv7s can come from Postgres `uuidv7()` or the Elixir `uniq` library ([ADR 0011](0011-uuidv7-ids.md)). The design first stated a rule for every aggregate: IDs made in Elixir by a context's repository, never by Postgres (commit 2a7b35b2). The same day it was narrowed to the Identity and Access context's PersonIds (commit 21a1aa7c); design.md still allows `uuidv7()` elsewhere (#47).

## Decision

The Identity and Access context makes PersonIds in Elixir with `uniq`, in its repository (`next_id/0`), so a Person has its ID before it is stored, and never asks Postgres for one (#47). Event Planning makes EventIds the same way (commits b5edfa19, 8e408bbe).

## Consequences

- An aggregate and the domain events that name it can be built before the insert.
- Outbox envelope IDs still come from Postgres: the outbox's ID column defaults to `uuidv7()` (`apps/server/priv/repo/migrations/20261205104606_create_domain_events_outbox.exs`).
- A UUIDv7 from `uniq` is not ordered within one millisecond, so ordering by EventId, as the event list does for newest drafted first, holds to the millisecond only (#82).
