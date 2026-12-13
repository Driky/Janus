# 0041. Discord server admin is read from each interaction's permissions and never stored

Date: 2026-12-05 · Status: Accepted

## Context

Discord server admins configure their Discord server's settings. Discord already knows who holds the Administrator permission. The first design listed "server admins" in the Server settings aggregate, as something stored (#49). The server never talks to Discord ([ADR 0020](0020-only-the-bot-talks-to-discord.md)).

## Decision

A member is Discord server admin when they hold the Administrator permission there; the Discord server's owner always does, since Discord grants the owner every permission. Discord is the authority, and nothing about it is stored. The bot reads the right from each interaction and sends it with the request that resolves who is acting (Discord Integration turns Discord's permissions into a plain fact). Only the bot's API token may state admin rights; the server's web layer refuses them from any other client, in one plug every endpoint that takes a Discord server uses, since Identity and Access trusts the Discord server it is given. The role check of Identity and Access answers from that fact, for the Discord server the member acts in only. The API names the role `discord_server_admin` in a resolved Person's `roles`.

Why (#49): a revoked admin loses the role on their next click, and nothing goes stale. The admin signal rides on the request that resolves the acting Person, which the bot already sends on every interaction, so it costs no second round trip.

Rejected (#49):

- Storing admins per Discord server: it would go stale on revocation, and keeping it in sync would need gateway member events the bot does not receive.
- The server asking Discord itself: it would break the rule that the server does not know Discord exists.
- Reading Nostrum's `member.permissions`: Nostrum 0.10.4 drops the field, so the bot computes Administrator from the guild cache and the member's roles (hooking Nostrum's raw payloads and forking Nostrum were rejected).

## Consequences

- A member who loses Administrator loses Discord server admin on their very next interaction.
- Outside any Discord server, as in a direct message, nobody is Discord server admin.
- It relies on one token per client ([ADR 0034](0034-one-api-token-per-client.md)). The web app, once it needs Discord server admin checks, will need a trusted source of its own, such as Discord OAuth guild permissions (#49).
- The bot fails closed: when it cannot read the guild or the member, the member is treated as not admin, with a warning, and the Person is still resolved (#49).
- No domain event is recorded for it, since nothing stored changes (#49).
