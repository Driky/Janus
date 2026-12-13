# 0048. Store an event's start as a UTC instant with its IANA zone, converted once from the wall clock

Date: 2026-12-06 · Status: Accepted

## Context

Organizers state an event's start on the wall clock of the zone they think in. The first contract gave an event a calendar day, with no time and no time zone, following "fixed date" literally; the repository owner overturned it: an event has a start (date and time of day) and a duration, in a stated time zone (#28, #59).

## Decision

The organizer states the start on the wall clock of an IANA zone; it is converted to a UTC instant once, with the zone's rules, and stored as that instant, with the zone and the duration. Every date and time is stored in UTC. A start the zone's clocks skip (the gap of a daylight saving change) is refused, and one they read twice takes the earlier instant.

The request takes the local wall time, the zone and the duration; the response gives the UTC start and end with the zone, and the database stores the start as a `timestamptz` (#59).

## Consequences

- Should the zone's rules change before the event, the instant keeps its UTC moment, and the local time it shows moves: an accepted trade-off (#59).
- A reschedule to another zone alone, at the same instant, keeps the moment people confirmed for, so nobody's Going is cleared and nobody is asked again.
- Zone names are exact, letter case included (`Europe/Paris`, not `europe/paris`), since the time zone database has no list of names to correct against: a usability cost (#59, [ADR 0049](0049-compile-in-the-time-zone-database.md)).
- The bot writes local times with its own time zone database rather than the server sending a display string, and writes a zone it does not know in UTC, saying so (#59).
