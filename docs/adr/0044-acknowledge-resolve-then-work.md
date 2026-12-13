# 0044. Every interaction is acknowledged first, then resolves the acting Person, then works, through one runner

Date: 2026-12-05 · Status: Accepted

## Context

Discord requires an answer to an interaction within 3 seconds. Every interaction resolves the acting Person, which registers a Person on their first interaction (#44, #47). At first each handler had to remember to call the Person step itself, after its acknowledgement (#44).

## Decision

Every interaction the bot handles, a click, a form's submission, a pick in a dropdown or a slash command, is acknowledged first, within Discord's 3 seconds, then resolves the acting Person, then does its work, in that order: a handler gives only its acknowledgement and its work, and one runner calls them in that order. A handler has no entry point of its own, only those callbacks, and its work receives the resolution as an argument, so it only ever runs with the Person already resolved (#44). An acknowledgement may read what it needs to build itself, with no side effect and a timeout that keeps it within the 3 seconds.

Rejected (#44):

- Resolving the Person in the router, before the handler: it would spend Discord's 3 second window on up to 3 seconds of server timeout.
- Resolving after the handler: too late for handlers whose command needs the Person.
- A template method injected with `use`: each handler would carry an entry point needing a guard against overrides, and nothing would stop the consumer calling a module that never used the template.

## Consequences

- The build checks every handler in the bot's tables implements its behaviour (in `@after_verify`, so the consumer and router do not recompile whenever a handler's dependencies change, #44); a test traces the order, and a test over the compiled code fails when any module but the runner resolves the Person, when any but the runner and the custom ID routing sends an interaction response, or when any module calls a table handler's callbacks by name. That test reads compiled code because xref cannot see the bot's dynamic Discord API calls; its blind spot is a callback called through a variable module with a function name computed at runtime (#44).
- Discord opens a form only as an interaction's first answer, so a mode button's acknowledgement is its form, prefilled with the time zone the server suggests. The choice of mode reads `getNewEventDefaults` so a member in a Discord server with no forum channel is turned away before choosing, and the mode button reads it too, since a Try again or an old message reaches it without the choice, and it reads the zone anyway.
- The runner catches a handler's crash and logs it without call arguments, which slash commands gained too (#44).
- Autocomplete goes through the same runner but is a stated exception ([ADR 0055](0055-autocomplete-resolves-no-person.md)).
