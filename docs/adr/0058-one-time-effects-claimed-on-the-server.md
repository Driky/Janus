# 0058. One-time effects are claimed and completed on the server

Date: 2026-12-11 · Status: Accepted

## Context

A critical handler's effect that must happen once per domain event (the confirm request, an `EventScheduled`'s or an `EventRescheduled`'s asking to confirm again) cannot rely on a lookup of what was done: during Coolify's overlap two bots both live on the stream handle the same domain event, both look, find nothing and both post.

## Decision

The handler claims the effect first, with `claimOneTimeEffect`, naming the effect, the domain event by its `event_id` and `event_version` (which name exactly one domain event, [ADR 0056](0056-event-version.md)), the run and a lease (25 seconds: the 15 second handler timeout and 10 seconds for its last Discord requests, under the 30 seconds after which the server first retries a frozen Event). The server answers in one statement on `domain_events.one_time_effects`, an insert that takes the record it conflicts with only when it may, so two claims at once never both take it: `first`, `resumed`, `held` or `completed`. The run completes it once done whole. A `held` answer fails the handler, so its Event freezes and the server's retry finds it completed or resumes it ([ADR 0054](0054-critical-handlers-freeze-their-event.md)). The record lives in the outbox's schema, since it is a consumer's bookkeeping, not a fact of the planning. It is generic, keyed by an effect name (`confirm_request` first, then `poll_closed_notice` and `poll_bump`), so each later mention or direct message reuses it (#89).

Rejected: treating `held` as success, which would lose the request if the holding bot is killed before it finishes (#89).

## Consequences

- The cost of the overlap is a freeze of about 30 seconds, with the paused line on the Event's cards (#89).
- A resumed effect looks in Discord for what it already did and does only the rest: the confirm request looks in the post from one minute before the first claim, at most 5 pages of 100 messages, and past that bound posts anyway with a warning, since a double mention beats a lost request (#89). The lookup relies on Read Message History ([ADR 0042](0042-bot-install-permissions.md)).
- Retention deletes a record once its domain event's outbox row is gone, since no consumer can be handed that domain event again: a replay, a retry and a read from the start all need the row.
- A rollback past its migration, or a database restore, forgets completed requests, so a later replay would mention everyone again (#89).
