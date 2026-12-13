# 0007. Custom IDs carry the action and the event ID, and an action once posted is never renamed

Date: 2026-12-03 · Status: Accepted

## Context

Buttons, dropdowns and forms live on messages that outlast any bot process, and the bot holds no state ([ADR 0006](0006-bot-holds-no-state.md)). The first design said each button carries the action and the event ID, so buttons on old messages keep working after a restart (commit c5f68d86); the format and the never-rename rule were spelled out when button routing was built (#44, commit b316937e).

## Decision

The custom ID is `<action>`, or `<action>:<event_id>` for a control tied to an event; the event ID is optional so that buttons tied to no event, such as the Start here post's, carry none (#44). The action is lowercase snake case of at most 63 characters, so that with the colon and the 36-character UUID it fits Discord's 100-character limit, which Discord was seen to enforce (#44). The event ID's UUID shape is checked, not its version 7, so it stays valid if the server ever makes another version (#44).

An action, once posted, is never renamed, removed or given another meaning: a changed behaviour gets a new action (for example `confirm_cancel_draft` rather than `confirm_cancel_event` given another meaning, since confirmations already posted keep theirs), and the old one keeps a handler unless it is retired on purpose. Each action is declared tied to an event or not; a malformed or unknown custom ID, or one whose event ID disagrees with its action, is answered privately that the control no longer works.

Rejected: a version prefix such as `v1:` in the custom ID. Compatibility comes from the never-rename rule instead, and a prefix can still be added later, since today's IDs would read as an implicit version 0 (#44).

## Consequences

- Buttons on old messages keep working after a restart and across deploys.
- Old actions accumulate handlers until retired on purpose; a retired action answers that the control no longer works rather than disappearing (#44).
- Without that private answer Discord would show "This interaction failed" (#44).
- The Overview tab's Refresh is an action of its own, `refresh_event_view`, rather than `open_event_view` again, since Details answers a public card with a new private reply where Refresh edits the private card it sits on.
- The confirm request reuses the status card's `confirm_attendance` and `decline_participation`, so the existing handlers answer them.
- Forms and dropdowns follow the same format, routed apart from buttons, so a form's action may share the name of the button that opens it.
