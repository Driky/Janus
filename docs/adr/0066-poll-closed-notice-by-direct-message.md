# 0066. The organizers learn a poll closed by a direct message, sent without opt-in

Date: 2026-12-14 · Status: Accepted

## Context

A poll closed at its deadline with no date chosen waits for its organizers ([ADR 0064](0064-a-date-poll-closes-once.md)), who must learn it. Notifications go by mentions in the event post first, direct messages being opt-in, and the opt-in (#62) and the action list (#50) are not built; the withdrawal notice took the public mention for that reason ([ADR 0057](0057-withdrawal-notice-mentions-organizers-in-the-post.md)). The organizers' call to pick must not be a public message (#140).

## Decision

The bot sends each organizer with a Discord account a direct message, the poll-closed notice, with the tally, the clear leader or the tie, a link to the event post, and `/event view` as the other way to the setup card. It takes no opt-in: it goes to organizers, about an event they run, and only when the deadline closed the poll with no date chosen. It is the bot's first direct message.

## Considered options

- A mention of the organizers in the post, as the withdrawal notice: refused, a public message.
- Waiting for the action list (E6) and a "Pick the date" pending action: the event could sit in Picking a date unnoticed until then.

## Consequences

- An organizer who blocks direct messages from the Discord server gets nothing; it is logged. The status card still says, publicly, that the poll is closed and the organizers pick the date: its content, not a message.
- An organizer with no Discord account is reached only by email, not built yet.
- The opt-in of #62 governs the other direct messages, not this one.
