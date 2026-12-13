# 0049. The time zone database is the `tz` library, compiled in

Date: 2026-12-06 · Status: Accepted

## Context

Elixir's `DateTime` needs a time zone database, in the server and the bot ([ADR 0048](0048-store-instants-in-utc-with-their-zone.md)), and the standard library has none. The server converts a wall clock start to a UTC instant and refuses a zone the IANA database does not name (commit 168be483); the bot writes when an event takes place in its zone, rather than the server sending a display string (commit cdddc091, #59).

The choice was made during the #59 build, when the scope moved from a calendar day to a start, a duration and a time zone. The only alternative named was `tzdata`. The reason given was that `tz` has no runtime network updates, unlike `tzdata`; it came from the building agent's prior knowledge and was not checked against either library's documentation at the time. No other library was considered.

`docs/agents/elixir.md` forbids adding a dependency unless asked, with date and time parsing (`date_time_parser`) as its exception. A review of #59 flagged `tz` as added without being asked; it was kept, reading that exception as covering a time zone database, without the owner confirming.

## Decision

`tz` provides the IANA database, set as `:time_zone_database` in both apps' config. Its data is compiled in, and neither app runs an updater, so the data never changes at runtime.

## Consequences

- A newer time zone database ships with a release. When zone rules change, an event keeps its UTC instant and the local time it shows moves only once a release with the new data is deployed ([ADR 0048](0048-store-instants-in-utc-with-their-zone.md)).
- `tz` itself has no list of zone names to correct a member's typing against, so zone names must be typed exactly, letter case included (#59).
- The server and the bot each carry their own copy; both pin `tz` 0.28.4 exactly (`apps/server/mix.exs`, `apps/bot/mix.exs`).

## Notes

Checked against the libraries' documentation on 2026-12-13, after the decision; this was not part of the original reasoning:

- "No runtime updates" is how Janus configures `tz`, not something `tz` is unable to do. `tz` offers an opt-in updater (`Tz.UpdatePeriodically`, which needs `mint` and `castore`) and a watcher that only reports a new database (`Tz.WatchPeriodically`). Neither app starts one.
- `tzdata` downloads updates daily by default over `httpc`, but `config :tzdata, :autoupdate, :disabled` turns that off. So the difference between the two libraries is the default, not what each can do.
- A list of zone names is available from the companion library `tz_extra` (`TzExtra.time_zone_identifiers/1`), which could lift the exact-case constraint if it were added.
