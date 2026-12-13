# 0061. Going and Can't make it carry the version of the date they were drawn for

Date: 2026-12-12 · Status: Accepted

## Context

A reschedule turns those Going back to Interested and asks for confirmations again ([ADR 0059](0059-reschedule-turns-going-back-to-interested.md)). The status card and every confirm request posted before keep their Going and Can't make it buttons, and a click can be queued behind the reschedule, so it would confirm or decline a date the member never saw. A confirm request can also be left unfinished (a frozen Event, a bot down or lagging, a replay) and resumed after another domain event set the date.

## Decision

The event keeps `schedule_event_version`, the Event version of the domain event that set its current date, written in the statement that records it. The Going and Can't make it of a confirm request, and of a Scheduled event's status card, carry it (`confirm_attendance:<event_id>:<schedule_event_version>`, `decline_participation:<event_id>:<schedule_event_version>`), and the server refuses a click whose number is not the event's (`409 date_changed`), checked in the same conditional write that records the answer, recording nothing. A confirm request asks only while its own domain event is the one that set the event's date.

## Consequences

- Editing earlier requests to drop their buttons was the weaker alternative, since an edit can fail or come late (#99).
- The member is told privately that the date changed and given the date the event has now, to click again on the latest request or the status card. A repeat answer (already Going, already Declined) is answered as a repeat before the date check (#99).
- A button posted before the number existed is taken only while the date is the one publishing set (`date_changed_since_publishing`), since the bot draws the post again with numbered buttons once a set date or a reschedule changes it (#99, commit a4c9efb5).
- An action is never renamed or given another meaning ([ADR 0007](0007-button-custom-ids-and-never-rename.md)), so the numbered buttons and their handling stay for as long as such buttons are posted.
- A request left unfinished asks nobody once another domain event set the date, even to the same date, and everyone Interested is mentioned once per domain event that set it.
- Set date, reschedule and the number reach production in one deploy, so no `schedule_event_version` is backfilled (#99, commit 88e87ac8). An older bot cannot read `date_changed`, so a rollback of the bot is followed right after by the server's (#99).
