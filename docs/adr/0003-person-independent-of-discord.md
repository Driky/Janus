# 0003. A Person is independent of Discord, and a PersonId is never a Discord ID

Date: 2026-12-03 · Status: Accepted

## Context

Janus is used from Discord and from the web app. A web-only Person has no Discord identity: they arrive through an invite link and sign in by email, and can connect a Discord account later, the two identities merging into one Person. Each Discord member carries a Discord user ID, a snowflake. The story that registers a member asks for a Person "so that my history belongs to me, not to a Discord ID" (#47).

## Decision

The domain model rests on a Person who is independent of Discord. The shared kernel's `PersonId` is internal, a UUIDv7, never a Discord ID. A Person holds linked identities (Discord account, email with sign-in link, passkeys): at least one, and none linked twice. A member's first interaction with the bot registers their Person with a linked Discord identity.

## Consequences

- Identity comes first in the build order, since every later step depends on a person not being a Discord ID.
- Linking a second identity merges two Persons into one and keeps both histories; whose RSVP, votes and shares win when both are in one event is an open question.
- Discord Integration translates Discord interactions into domain commands, and no Discord type crosses inward.
- The bot resolves or registers the Person through one idempotent endpoint, `POST /api/persons/discord`; separate lookup and create calls were rejected, as they need two round trips and can race (#47).
- A Discord user ID is carried as its decimal string and stored as `text`; `bigint` was rejected because it overflows above 2^63 (#47).
- A Person's display name is their Discord global name, falling back to the username, not a Discord server nickname, because a Person spans Discord servers (#47).
- PersonIds are made in Elixir ([ADR 0037](0037-generate-ids-in-elixir.md)), and the event endpoints name the acting Person by PersonId ([ADR 0046](0046-acting-person-by-person-id.md)).
