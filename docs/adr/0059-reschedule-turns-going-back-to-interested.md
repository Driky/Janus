# 0059. A reschedule turns every participant Going back to Interested

Date: 2026-12-12 · Status: Accepted

## Context

An organizer reschedules a Scheduled event so that the group follows the new date, and confirmations are requested again (#99). A participant Going confirmed for the date the event had then.

## Decision

A reschedule that moves the start or the duration turns every participant Going back to Interested, in the same transaction, each keeping their place in the roster's order (the Participation aggregate's `back_to_interested/1`); Declined, Withdrawn and Removed participants are left as they are. It records `EventRescheduled`, with the PersonIds whose Going it cleared, then `RosterChanged` when anyone was Going. The confirm request then asks everyone Interested now, those whose Going was cleared included. A change of time zone alone, at the same start instant for as long, clears nobody's Going and asks nobody, since the moment people confirmed for did not change (#99).

## Consequences

- The Going count drops at each reschedule until people confirm again, and the history keeps who had confirmed.
- The confirm request says the date changed and asks "Can you make it on the new date?", since most of those asked never said they were coming.
- Declined and Withdrawn participants are not on the roster, so they are not asked; the request in the post is visible to them, and Interested brings them back (#99).
- A button drawn for the old date must not confirm the new one ([ADR 0061](0061-going-and-cant-make-it-carry-the-date-version.md)).
- Keeping Going instead would need only the repository's turn-back step and the payload field removed (#99).
