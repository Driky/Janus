# 0051. The bot finds an unrecorded event post in Discord by its title and marker, and sweeps duplicates

Date: 2026-12-06 · Status: Accepted

## Context

The bot creates an event's forum post, then records it on the server. A kill between the two leaves a post the server does not know, and the bot holds no state ([ADR 0006](0006-bot-holds-no-state.md)). Two bots during an overlapping deploy can both create one: Coolify keeps the old bot running until the new one is healthy, and both handle the same domain events meanwhile (#151, #64).

## Decision

The status card's footer is the post marker, `Event ID <event_id>`, and the post's title is the event's. A post created but not recorded is found again in Discord: a post the bot owns, titled as the event, created since the event (a snowflake and a UUIDv7 both carry their creation time, with a minute's margin for clock differences), open or among the most recently closed (one page), whose status card carries the marker. The creation time spares reading the first message of a recurring event's earlier posts of the same title. The server keeps the first post recorded. Every run that draws the whole post lists the forum again and deletes the bot's other posts titled as the event, created since it and carrying the marker, never the recorded post and never a post it does not own.

Rejected (#64):

- A claim on the server before creating: a dead claimant leaves the Event with no post, and a crash after creating still needs discovery in Discord.
- Discord's message nonce: it does not cover thread creation, its window is minutes long, and it is too short for a UUID.
- A hidden marker: nothing on the card could carry one.

## Consequences

- A run costs about eight Discord and server calls, up to about fifteen when it loses the record, and two overlapping bots can each create a post for a moment before one is deleted, so a forum notification may flash (#64).
- The title filter assumes the title has not changed since the post was created; the feature that renames events must revisit it.
- An unrecorded post deeper than the first page of closed posts is not looked for (#64).
- A sweep never fails a run whose post is drawn; what it left waits for a later sweep.
- A post a moderator deleted is left gone; replacing it is a later decision, since the reference is first writer wins (#64).
