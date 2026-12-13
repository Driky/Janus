# 0050. A stream message the bot's stream crashes on three times in a row is parked

Date: 2026-12-06 · Status: Accepted

## Context

A stream message on which the bot's stream process itself crashes (a bug in the stream or dispatch code, or a domain event it cannot decode) would crash it again at every restart, since the restart resumes from the checkpoint saved just before it ([ADR 0047](0047-server-keeps-consumer-checkpoints.md)). The process crashes within a second each time, its supervisors give up, and the bot stays down until someone resets the checkpoint by hand (#151, #152). The bot loses its memory on a restart.

## Decision

The bot reports each crash tied to a stream message, and the server keeps the count in `domain_events.stream_crashes`. Crashes are counted, not starts at one checkpoint, which a quiet outbox gives at every deploy. The third crash in a row at one position parks the stream message in `domain_events.parked_stream_messages` and moves the checkpoint past it, in one transaction. A Janus admin lists, replays or dismisses parked stream messages; a replay comes out of the stream's order and moves no checkpoint. The bot waits 2 seconds before crashing when the server counted or may count the crash, so its supervisor (3 restarts in 5 seconds) does not give up while the server parks, however many bad stream messages come in a row: OTP counts restarts in whole seconds, and restarts 2 whole seconds apart never put 3 within 5 seconds.

Rejected (#152):

- Counting starts at one position, as the issue first recommended: on a quiet outbox every deploy restarts at the same checkpoint with nothing wrong, so a healthy stream message would be parked after a few deploys.
- The bot parking at its fourth start: two requests that are not atomic, and no answer for a crash before the stream message is reached.
- Resetting the checkpoint to before a parked stream message to replay it: every later stream message would be handed on again, repeating one-time effects.

## Consequences

- One bad stream message no longer stops the stream for good.
- A dismissal records who, when and a required reason, and deletes nothing; retention keeps the rows from the lowest open or replaying parked stream message on, since a replay needs its outbox row (#152).
- Handlers stay idempotent for replays too.
- A crash the bot cannot tie to a stream message, or whose report the server refused for good, gets no wait and still stops the bot after a few restarts, rather than leave it up without the server's domain events (#152).
- A server that keeps failing crash reports with an error that may pass never parks: the stream restarts every few seconds for as long as it lasts, the bot staying up for Discord interactions, and its only signal is the repeated crash log and telemetry with `parked: false` (#152). This is intended, since the server may count the next report.
- Held stream messages of a frozen Event reuse the parked stream messages table ([ADR 0054](0054-critical-handlers-freeze-their-event.md)).
