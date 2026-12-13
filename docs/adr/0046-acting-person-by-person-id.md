# 0046. The event endpoints name the acting Person by PersonId

Date: 2026-12-06 · Status: Accepted

## Context

`setForumChannel` names the Discord member who acts. The event endpoints are shared by both clients, and the web app, whose users may be web-only Persons with no Discord account, only knows a Person (#28).

## Decision

The event endpoints name the Person who acts by their PersonId (`acting_person_id`), not by restating the Discord member as `setForumChannel` does, so both clients get one shape (#28). The event list of a Discord server (`listEvents`) does too: it takes the Discord server in its path but names no Discord member, since no admin rights are involved. The bot sends the Person its interaction runner resolved; the web app sends the Person of its signed-in session. The reads that run before any Person is resolved (`getNewEventDefaults`, `getDraftAgainDefaults`, `findEventsByName`) are the bot's alone and name the member by Discord user ID, registering nobody.

## Consequences

- The bot's runner hands every handler the resolved PersonId (#28).
- A web token is trusted to state any PersonId, as the bot token is trusted to state any Discord user: a backend for frontend, its token used server-side only (#28). Admin rights still come from the bot's token alone ([ADR 0041](0041-discord-server-admin-read-per-interaction.md)).
- The web app's session must hold a PersonId (#28).
- Reading an event may name no Person, and such a reader sees published events only: the bot's domain event handlers act for none. Putting the publisher's ID in `EventPublishedData` was rejected, because stream handlers render state with no actor (#28).
- The `EventScheduled` handler reads the roster (`getEventRoster`) for no Person to mention those Interested now, rather than the personal event view read as the organizer who set the date, whose Person a merge could leave gone, failing the read for good.
- A read the bot needs by Discord user ID is its own bot-only operation rather than a Discord ID added to `getEvent`, whose `acting_person_id` is never a Discord ID: an exact contract per operation won over reuse (#162).
