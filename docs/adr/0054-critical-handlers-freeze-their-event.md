# 0054. A critical handler's failure freezes its Event, which the server retries

Date: 2026-12-11 · Status: Accepted

## Context

Moving past a failure ([ADR 0043](0043-move-past-handler-failures.md)) is right for a handler that redraws current state, but not for one with a one-time effect that later handlers depend on (a direct message, a mention, a confirm request): skipping it loses the effect for good, and handling the Event's next domain events as if it had happened can be wrong. The gap was known since the bot first consumed the stream (#46), and had to close before the first handler with such an effect (#153).

## Decision

A handler is **critical** when it has a one-time effect that later handlers depend on, or when no later domain event of the Event would repair its effect. Its failure on a domain event about an Event freezes that Event for the consumer: the server parks the stream message as held and saves the checkpoint, and every later stream message about the Event is held behind it, in order, while stream messages about other Events carry on. The server, not the bot, retries the head (30 seconds, then doubling, then every 10 minutes, without a limit), and alerts the Janus admin once a freeze has lasted 10 minutes. A critical handler succeeds, doing nothing, wherever there is nothing to do.

How it was shaped (#153):

- The envelope carries `event_id`, so a consumer groups an Event's stream messages without reading payloads; the server checks it against the outbox row and does not trust the bot's value.
- The server drives every retry and resume, never a bot, and claims each replay once, so two overlapping bots never both retry one frozen Event. The stream marks every stream message of a frozen Event as `event: held`, which covers a bot restart and an overlapping bot without the bot loading anything at start.
- A retry replays the whole domain event, every handler, as parked replays do: rerunning only the failed handler would mean the server storing the bot's handler names.
- Held stream messages reuse the parked stream messages table, so they get retention, the fold, replay and dismissal for free ([ADR 0050](0050-park-a-stream-message-after-three-crashes.md)).
- The second rule ("lost for good") was added once the existing handlers were classified: the `EventPublished` and `EventCancelled` handlers converge, but no later domain event of the Event would redraw them (#153).

The first schedule doubled up to 1 hour and alerted at the fifth failed retry, about 15 minutes in. At the repository owner's request the alert now goes by time, after 10 minutes of critical failure, and the cap is 10 minutes, so no gap between retries passes 15 minutes once the job interval and the bot's handling are added (#153).

## Consequences

- A cause that passes, such as Discord away for an hour, needs nobody; a lasting one reaches the Janus admin within 15 minutes, and a failure that passes within a few minutes alerts nobody.
- Later stories classify each new handler by the same rule.
- The organizer's Refresh can ask for a retry now (`retryFrozenEvent`), which neither counts nor grows the delay; the status card and setup card say updates are paused while a problem is fixed and nothing anyone does is lost, as settled with the user (#153).
- A lost tag or permission heals at the next retry once `/setup` runs again; a deleted forum or a bot removed from the Discord server does not, and the Event stays frozen until a Janus admin dismisses its head (#153).
- Two overlapping bots can still reorder duplicates of an Event's stream messages in a narrow window, which is documented and accepted (#153).
