# 0002. The bot requests the Server Members permission, behind a switch

Date: 2026-12-03 · Status: Accepted

## Context

The "Someone leaves the event post" policy needs the bot to notice when a member leaves an event post. The first design left open at which server count Discord reviews the Server Members permission (commit c5f68d86), and a spike answered it (#39, [finding](../spikes/server-members-intent-review.md)): since June 10, 2026 there is no server count any more. The permission is a self-serve toggle in the Developer Portal below 10,000 unique users who can see the app across its servers, and needs a Discord review past that, with 90 days to apply after Discord's notice and a reapplication every year. Discord shows the app no user count, so Janus cannot see the threshold coming.

Without the permission, the gateway reports only the bot's own thread membership changes, but the REST call Get Thread Member still answers "does this person still follow this post?" for one person at a time; the spike observed it working without the permission and recommended that on-demand check at every scale (#39).

## Decision

The bot requests the Server Members permission so it can notice when someone leaves an event post, in real time, through `THREAD_MEMBERS_UPDATE` gateway events. The project owner chose this over the spike's recommendation, accepting the review past 10,000 users and the yearly reapplication (#39, [finding](../spikes/server-members-intent-review.md)). The feature that uses it can be switched off.

Rejected (#39, [finding](../spikes/server-members-intent-review.md)):

- Checking membership on demand with Get Thread Member: needs no permission and no review, but detects a leave only at the next check. It stays the documented fallback.
- Comparing a post's `member_count`: approximate, capped at 50, counts the bot and other followers, and says nothing about who left.
- List Thread Members: needs the permission anyway (observed 403 without it).

## Consequences

- Below 10,000 users who can see the app, the permission is a portal toggle; past that, Janus depends on Discord's review and its yearly renewal. During a review the app keeps the permission and keeps joining servers ([finding](../spikes/server-members-intent-review.md)).
- The permission is enabled when the leave-the-post story is built, not before (#63, [finding](../spikes/server-members-intent-review.md)): the portal toggle on the dev and production applications and `GUILD_MEMBERS` in the bot's identify intents go together, since the toggle alone delivers nothing and the intent without the toggle closes the gateway with `4014`. Until then the bot identifies with `[:guilds]` only (#6, `apps/bot/config/config.exs`).
- The switch is a setting per Discord server (slicing S-126, #66). The permission is application-wide, so a Discord server that switches the feature off still sends the events, and the bot only stops reacting to them ([finding](../spikes/server-members-intent-review.md)).
- Should Discord deny or remove the permission, the fallback is the on-demand Get Thread Member check, not the switch ([finding](../spikes/server-members-intent-review.md)).
- The permission also delivers `GUILD_MEMBER_ADD`, `_UPDATE` and `_REMOVE` on every server, which the bot drops at the anti-corruption layer without storing them ([finding](../spikes/server-members-intent-review.md)).
- A leave while the bot is disconnected is missed when the bot starts a new gateway session rather than resuming one; whether to add an on-demand check after a new session is left to the leave-the-post story (#39).
- The bot keeps a permanent gateway connection, which this detection needs (see [ADR 0006](0006-bot-holds-no-state.md)).
