# 0043. A handler failure is logged and moved past, not retried by the stream

Date: 2026-12-05 · Status: Accepted

## Context

The bot handles the domain event stream one stream message after the other. A retry would hold up every stream message behind it. The first handlers only redrew status cards, which a later domain event about the same thing redraws again (#46).

## Decision

Each handler runs in a task of its own with a timeout (15 seconds), and a failure (raise, throw, exit, error return, timeout) is logged with the handler, the domain event's type, envelope ID and stream position, and counted by a telemetry event, without stopping the other handlers or the stream. The log names only the shape of the failing value, never the payload (#46). The position moves past every stream message once it is dealt with, a stream message whose handlers failed included. Such a handler renders current state, so the next domain event about the same thing repairs what a failure missed. A handler may retry within its own time.

The timeout was 5 seconds at first and became 15 for every handler with the first handler that draws an event post (#64): a draw takes about eight Discord and server calls, up to about fifteen when another run's post won the record, and Nostrum pauses every request for up to 5 seconds on a 429. Drawing an event post retries once, when a failure that may pass stopped it and an attempt's time (5 seconds) is left, because no later handler for the Event existed yet to repair a single `503` (#64). An attempt starts only with that time left, so the retry runs only when the first attempt failed within 9 seconds: 15 seconds do not cover two attempts slowed by Discord's rate limits, and a kill between creating a post and recording it leaves a post only the next run finds by its marker.

## Consequences

- Every handler must be idempotent and render current state.
- The rule left a known gap from the start: a handler whose effect must not be lost needs its own retry or a record on the server (#46). That exception is [ADR 0054](0054-critical-handlers-freeze-their-event.md): a handler with a one-time effect cannot be moved past.
- The stream's 9 second shutdown can cut a handler's run short; the next run finds or sweeps what it left (#64, [ADR 0051](0051-find-event-posts-by-marker-and-sweep-duplicates.md)).
- A crash of the stream process itself is handled apart ([ADR 0050](0050-park-a-stream-message-after-three-crashes.md)).
