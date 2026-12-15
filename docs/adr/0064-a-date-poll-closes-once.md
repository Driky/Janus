# 0064. A date poll closes once, and its event keeps Picking a date until a date is set

Date: 2026-12-14 · Status: Accepted

## Context

The design recorded `DatePollClosed` both when the deadline passed and when an organizer picked, without saying whether a pick after the deadline closes the poll twice, what the deadline leads to without auto-accept, or what a set date or a cancel does to an open poll (#140).

## Decision

A date poll is closed once and for good, by whichever comes first: its deadline, an organizer closing it early, a pick, a set date or the event's cancel. `DatePollClosed` is recorded then, in the transaction of what closes it, and never again for that poll. Closed with no date chosen, the event stays Picking a date and waits for its organizers, who pick an option, set any date directly, or open a new poll that replaces the closed one. Options, deadline and settings are never edited.

## Considered options

- Falling back to Gauging interest at the deadline: the status card would lose the tally the organizers pick from.
- Refusing Set date while a poll exists: it would force a new poll for a date the group agreed on elsewhere, and take control from the organizers.
- Editing the deadline of an open poll: set aside, so extending a deadline means a new poll and everyone voting again. A story of its own if that cost shows.

## Consequences

- With auto-accept on and a clear leader, the deadline closes the poll and schedules the event in one transaction, so nothing ever finds the poll closed and its date still to choose. The deadline may be acted on late, by a server that was down past it, and past the start of the clear leader: that date is not chosen, since no date is ever set in the past, and the event waits for its organizers as after a tie.
- An event can stay Picking a date for good if its organizers never act; the poll-closed notice ([ADR 0066](0066-poll-closed-notice-by-direct-message.md)) is what tells them.
- No poll is left open on an event that is scheduled or cancelled, so "open" never has to be read together with the event's status.
- An event holds several polls over time, one open at most; the ballots of a replaced poll are kept and count for nothing.
