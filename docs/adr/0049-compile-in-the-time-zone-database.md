# 0049. The time zone database is the `tz` library, compiled in

Date: 2026-12-06 · Status: Accepted

## Context

Elixir's `DateTime` needs a time zone database, in the server and the bot ([ADR 0048](0048-store-instants-in-utc-with-their-zone.md)). The server converts a wall clock start to a UTC instant and refuses a zone the IANA database does not name (commit 168be483); the bot writes when an event takes place in its zone, rather than the server sending a display string (commit cdddc091, #59).

## Decision

`tz` provides the IANA database, set as `:time_zone_database` in both apps' config; its data is compiled in and never updated at runtime.

## Consequences

- A newer time zone database ships with a release.
- `tz` has no list of zone names to correct a member's typing against, so zone names must be typed exactly, letter case included (#59).
- The server and the bot each carry their own copy; both pin `tz` 0.28.4 exactly (`apps/server/mix.exs`, `apps/bot/mix.exs`).