# 0052. A Discord server admin has no organizer right of its own

Date: 2026-12-07 · Status: Accepted

## Context

The first design listed server admins among the roles beside the organizer, the co-organizers and the bot admin, and the story that recognises them said a server admin acts as organizer on any event in their Discord server (#49). Publishing was built that way: a Discord server admin of the event's Discord server could publish a draft they did not organize (#161). The user settled the role during #159 (#161).

## Decision

A Discord server admin configures their Discord server's settings (the forum channel with `/setup`, the notice channel, defaults for new events). Like anyone, they are an organizer only of the events they drafted or were named co-organizer of, publishing included (commit 8989b178, #159).

## Consequences

- Only an event's organizers publish it, set its date or place, reschedule or cancel it, whatever their role in its Discord server, so a Discord server admin who does not organize an event cannot publish it for its organizers (#161). Publishing takes no Discord server context.
- "Acts as organizer" and "is an organizer" are the same thing: `acts_as_organizer?/3` became `organizer?/2` (#161).
- Moderation on any event is the bot admin's role, and the Janus admin's as the highest authority (#159).
- Admin rights are still read from each interaction ([ADR 0041](0041-discord-server-admin-read-per-interaction.md)); they gate the Discord server's settings.
