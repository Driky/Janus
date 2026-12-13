# 0006. The bot process holds no state of its own

Date: 2026-12-03 · Status: Accepted

## Context

The bot keeps a permanent connection to Discord, needed to see people leaving posts. It is deployed and restarted on its own ([ADR 0018](0018-bot-is-an-independent-process.md)), and during a deploy two bots run side by side.

## Decision

The bot holds no state of its own: it keeps nothing on disk. What it needs across restarts is held by the server: server settings are owned by Discord Integration and stored by the server, and its position in the domain event stream is a checkpoint per consumer on the server ([ADR 0047](0047-server-keeps-consumer-checkpoints.md)). What only Discord knows (the Start here post, an event post the bot created but could not record) the bot finds in Discord each time.

The rule has been applied each time the bot needed something across restarts:

- The stream position first lived in the bot's memory only, so every restart replayed the whole outbox; the bot storing it itself was rejected as contrary to this rule (#46). It then moved to a server-held checkpoint per named consumer, a bot-side table or file being rejected for the same reason (#151).
- Parked stream messages, and the count of crashes at one position, are kept on the server, next to the checkpoints, since a restart loses the bot's memory (#152).
- A button's custom ID carries the action and the event ID, so a click is routed by its custom ID alone after a restart (#44, [ADR 0007](0007-button-custom-ids-and-never-rename.md)).

## Consequences

- The bot can be replaced or moved to another host without migrating data.
- Things the bot posted must be recognisable in Discord: the Start here post by its tag and owner, an event post by its title and marker ([ADR 0051](0051-find-event-posts-by-marker-and-sweep-duplicates.md)).
- In-memory state (status card marks, remembered envelope IDs, frozen Events) is lost on a restart, and each such loss is a stated, accepted gap or is covered by the server.
- What the bot cannot carry in a custom ID is lost between interactions: the Try again on a refused form refills from the draft, not from what was typed, since holding a refused submission would need a new server-side record (#162).
