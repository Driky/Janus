# 0060. Two reschedules at once both store, the last to commit winning

Date: 2026-12-12 · Status: Accepted

## Context

A reschedule is stored by one conditional write under the event row's lock, raising the Event version, that takes effect only while the event is still Scheduled with the date read and its participants Going are exactly those read. A set date, by contrast, takes effect only on an event still gauging interest or picking a date, so two set dates at once record one `EventScheduled` and the other is refused as scheduled already.

## Decision

When the condition does not hold, the reschedule is decided again from what is stored: a cancel or the marking as took place committed in between refuses it, a Going or Interested click is taken into account, and two reschedules at once to different dates both store, the last to commit winning, each recording its `EventRescheduled` with the date it replaced (#99). A reschedule to the date the event already has records nothing and answers the event as stored, read again and decided again from it.

## Consequences

- A retried submission is harmless, and one that another reschedule overtook before that read moves the event back to the date asked for: a reschedule never answers another date as success.
- The history keeps every reschedule that stored, in the order of its Event versions.
- Only the confirm request for the date that stands asks anyone (#99), through the version of the date ([ADR 0061](0061-going-and-cant-make-it-carry-the-date-version.md)).
