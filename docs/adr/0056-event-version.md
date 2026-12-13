# 0056. Each Event carries a version that numbers its domain events in the order it changed

Date: 2026-12-11 · Status: Accepted

## Context

The stream's order across transactions is the order they took their IDs, not the order they committed ([ADR 0045](0045-read-the-outbox-by-transaction-horizon.md)), so one Event's domain events can arrive out of order. Example (#169): Alice clicks Going, her transaction writes first and waits on the event's row; the organizer reschedules and commits; Alice's confirmation then commits for the new date. The stream says confirmed, then rescheduled, and a handler that asks everyone confirmed before a reschedule to confirm again would wrongly ask Alice. Participation commands read the event row under a share lock, which would deadlock two RSVPs once they also had to update the row (#169).

## Decision

The Event holds its version, the count of the domain events recorded about it, kept on its row by the store and not by the domain's Event. Every command that records domain events about the event advances it by one per domain event, in its transaction and under the row's lock (for a participation, in the statement that checks the event's status, which replaces the share lock), and its domain events carry the consecutive versions. A row read before a row of its Event with a lower version is early: the stream sends it as held and the server freezes the Event for order until the lower versions arrive.

One version per domain event, not per transaction, so a version names exactly one domain event and a consumer can tell a duplicate, a late one or a missing one; with one per transaction, a transaction's second domain event would look like a duplicate of its first (#169). Whether a row is early is fixed once it can be read, so the server decides it the same way for every consumer, across restarts and overlapping bots (#169).

Rejected, decided with the user (#169):

- Keeping the stream's order and having every handler check current state again: a discipline that fails silently, and rules out read models built from domain events.
- A rule that every command locks the Event's row first: it relies on Postgres internals, and consumers cannot verify it.
- Ordering the outbox by commit (a global lock, a relay or logical decoding): the largest change, solving a global problem when only the order within one Event is needed.
- A reorder buffer in the bot: a freeze, a hold or a park saves the checkpoint at its own position, so a crash would lose what was buffered.
- Handling out of order and logging: critical handlers would act in the wrong order.

## Consequences

- The commands on one event take turns, a few milliseconds each.
- A test guard checks every event's version equals its highest outbox row's, with no gap; the outbox refuses a row about an Event without its version. The guard misses a command tested only with mocks; a command that adds 1 without the row's lock fails loudly on the unique index rather than misorder (#169).
- The bot detects late domain events by version and still dispatches them, with a warning, since their successors ran and skipping them would lose their effect (#169).
- An Event frozen for order does not show as paused, which would be wrong for a reorder of a few seconds; it does once a replay fails (#169). It is held back only for as long as the consumer takes to reach its lower versions, as a rule milliseconds, and nothing failed.
- During the deploy overlap an older server cannot record domain events about an Event, which members see as a failure reply and click again; accepting them would leave that Event's numbering wrong for good (#169).
