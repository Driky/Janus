# 0063. The server runs no outbox consumer: what it must do after a domain event, it drives from stored state

Date: 2026-12-12 · Status: Accepted

## Context

In-process domain event handlers run once the command has committed and are best effort: a node that dies between the commit and the dispatch loses them ([ADR 0005](0005-modular-monolith-with-outbox-domain-events.md)). Archiving an event that took place must survive a crash.

Archiving was first built as a durable outbox consumer in the server (`server:archive_when_took_place`), since the design then said an effect that must survive a crash reads the outbox (#84). It cost a generic consumer runner of about 600 lines with its tests, and carried a known race between two servers where one outbox row ended both handled and parked, firing a parked alert for an event in fact archived (#84). The repository owner then asked for an archiving delay (48 hours by default), which needed a scheduler anyway (#84).

## Decision

The server runs no consumer of the outbox. What it must do after a domain event, it drives from the state it stores, as the scheduler's jobs do: the archiving job reads the events Took place whose archiving delay has passed since they were marked (`took_place_at`), and the took place marking reads the scheduled events whose end has passed. Each job writes in a transaction per event, conditional on the stored state, so two servers side by side during a rolling deploy record one domain event per event.

Rejected (#84): keeping the consumer to schedule the archive, which would need the scheduler too: two mechanisms for one effect.

## Consequences

- A crash, a restart or a failed run loses nothing: the next run reads the row again. The poll bump job alone gives up on purpose: a bump more than an hour past its instant is skipped, since a late reminder would come close to the next one (#102).
- No checkpoint is needed for the server itself; the bot remains the only durable outbox reader.
- The generic server consumer, its crash handling and its forward-only checkpoint save were removed. Outbox retention deletes the retired consumer's checkpoint, crash record and parked stream messages at each run, since an older server during a rolling deploy writes its checkpoint back and a one-off delete would not stick (#84).
- While both servers run during that deploy, the older one still archives at once an event marked during the overlap, and rolling back restarts the old consumer, which archives at once every event Took place within the outbox retention (#84).
