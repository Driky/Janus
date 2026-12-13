# 0057. A withdrawal is told to the organizers by a mention in the event post, not by a direct message

Date: 2026-12-11 · Status: Accepted

## Context

When a participant withdraws, the organizers must learn it (#81). Notifications go by mentions in the event post first, with direct messages as opt-in and email for web-only Persons. Notification preferences do not exist yet, so nobody has opted in to direct messages, and email is not built (#81).

## Decision

The bot posts a notice in the event post whose text mentions each organizer with a Discord account, resolving those mentions alone, so Discord notifies them, and whose embed says the participant withdrew, naming them by a mention there, which notifies nobody, or by their display name. Its footer, `Withdrawal <envelope_id>`, marks the notice of that domain event. An organizer who is the participant is not mentioned, and with no organizer left to mention nothing is posted; an organizer with no Discord account is logged (#81).

## Consequences

- The notice is public in the post and is not taken back, so Withdraw has the danger style. Changing to direct messages would take notification preferences first (#81).
- Can't make it refuses a Withdrawn participant, as withdrawn, rather than turn them Declined: Declined would let them skip the rule that one who withdrew comes back only while the event accepts new attendees (a Declined Person may click Interested at any time), and would lose that they withdrew, which keeps their shares.
- The `ParticipantWithdrew` handler is critical by the second rule, since skipping it loses the notice for good ([ADR 0054](0054-critical-handlers-freeze-their-event.md)).
- A replay or retry finds the notice by its marker rather than post it twice. Two overlapping bots may both post: every run that posted or found the notice deletes all but the oldest, so the organizers may be notified twice before the sweep, since a mention's notification may outlive the deleted message. The sweep stops at the first message created more than the handler timeout after the oldest notice, rather than read a busy post to its end on every replay: a duplicate exists only when two runs searched before either posted, and each run posts within its own handler timeout of its start, so the later run's notice follows the earlier one's by less than the handler timeout, while a run that starts later finds the notice and posts none. A server-side claim keyed by the envelope ID was set aside, as new contract plus a lease for crashed runs (#81); the confirm request later took that route ([ADR 0058](0058-one-time-effects-claimed-on-the-server.md)).
- The search and the sweep need Read Message History, which the bot now gives itself on the forum, so `/setup` had to run again on every forum set up before ([ADR 0042](0042-bot-install-permissions.md)).
- Each run searches only what it can page through in about ten seconds, so a post with more messages than that since the withdrawal keeps the Event frozen until a Janus admin dismisses the held domain event (#81).
