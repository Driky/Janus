# 0047. The server keeps each consumer's stream checkpoint, and retention keeps what a checkpoint has not read

Date: 2026-12-06 · Status: Accepted

## Context

The bot holds no state ([ADR 0006](0006-bot-holds-no-state.md)). At first it kept its stream position and the envelope IDs it handled in memory only, and a missing `Last-Event-ID` replays the outbox from the start, since replaying beats losing domain events (#43, #46). So every restart (each deploy, each crash) replayed the whole outbox, which nothing ever deleted, and a handler with a one-time effect (a post, a mention, a direct message) would act again at each deploy (#46, #151). A server-held checkpoint was already named then as the natural upgrade once the replay hurt (#46).

## Decision

The server keeps each consumer's position in `domain_events.consumer_positions`, behind `GET`, `PUT` and `DELETE /api/domain-events/consumers/{consumer}/position`, where the consumer is the requesting client's own name, any other getting `403`. The bot loads it before its first connect and does not connect until the load succeeds, and saves it synchronously after every stream message that moves it. A retention job deletes, every hour, the rows recorded more than 30 days ago that come strictly before the lowest checkpoint and the outbox's last row.

Why each part (#151):

- The consumer is bound to the API client so a typo cannot create a stale consumer that holds retention back forever, and the web app's token cannot move the bot's checkpoint.
- The bot does not stream until the load succeeds, since reading from the start would replay everything; a server that answers `404` (too old, or a wrong base URL) therefore stops the bot's stream, logged, rather than replaying.
- Saving after every stream message bounds a crash's replay to the stream message in flight, for one small `PUT` per domain event. Batching per chunk or per time was rejected because a crash mid-batch replays the batch.
- A consumer that never saved holds retention back for nothing: it reads from the start of what is retained.

Rejected: the bot storing its position itself, a table or a file, which breaks the rule that the bot holds no state (#46, #151).

## Consequences

- A restart resumes where it stopped; at most the stream message in flight is handed on again.
- A checkpoint holds back every row past it, however old, with a warning and a telemetry event naming the consumer.
- After a restore, the Janus admin stops the bot first, since a running bot would save its position in memory again, restores, lets the server start, clears every checkpoint and starts the bot right after: a reader without a checkpoint holds nothing back, so a gap lets retention delete rows the bot was meant to replay (#151). Rolling the server back past the checkpoints rolls the bot back first.
- The checkpoint does not stop two live bots during a deploy overlap from both acting: both save the one checkpoint, last write wins, so the old bot can move it back a few stream messages (#151).
- With the position saved after every stream message, a stream message that crashes the stream process is met again at every restart, which [ADR 0050](0050-park-a-stream-message-after-three-crashes.md) answers (#151).
