# 0062. The archiving delay runs from the marking as took place, not from the event's end

Date: 2026-12-12 · Status: Accepted

## Context

An event that took place is archived, Done, once it is settled or no money is involved and its archiving delay, 48 hours by default, has passed: the delay leaves room to record remaining expenses (#84, commit af6c939d). The scheduler marks a scheduled event Took place once its end has passed, every minute and 10 seconds after the server starts, so an event whose end passed while the server was down is marked late.

## Decision

The marking keeps the instant it was made on the event, `took_place_at`, and the archiving delay (`archive_after`) runs from it, not from the event's end (#84). The server's archiving job reads the events Took place whose delay has passed since `took_place_at` and archives each, conditional on the stored event still being Took place.

## Consequences

- An event marked late still gets the whole delay; measuring from its end would archive it in the same minute and leave no room for remaining expenses (#84).
- A CHECK requires `took_place_at` exactly for Took place and every status after it; the migration backfilled it from each event's `EventTookPlace` outbox row, or from its end when that row was gone (#84).
- The job reads along a partial index of the events Took place by `took_place_at`, and the state lives in the event row, so a crash or a restart loses nothing ([ADR 0063](0063-server-drives-effects-from-stored-state.md)).
