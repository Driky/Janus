# 0053. Participation statuses in the reads are a closed enum, so a new status is a contract change

Date: 2026-12-10 · Status: Accepted

## Context

The server deploys before its clients ([ADR 0024](0024-deploy-the-server-before-its-clients.md)). A client skips a domain event type it does not know and ignores a role it does not know ([ADR 0039](0039-skip-unknown-domain-event-types.md)). The generated client refuses a value outside an enum the spec declares, failing the whole read. The Event's lifecycle status shipped as its full enum from the start, since adding values later breaks strict clients (#28); participation statuses arrive one story at a time.

## Decision

The personal event view (`getPersonalEventView`) lists the participation statuses it gives, the acting Person's own and each roster participant's, as an enum of the statuses that exist, and `EventListEntry`, in `findEventsByName` and `listEvents`, gives the member's own status as the same closed enum (#69, #82). A roster participant's status is only ever `interested` or `going`, since a Declined or Withdrawn participant is off the roster. A new participation status in these reads is a contract change the bot must decode, made by the story that adds the status.

## Consequences

- Since the server deploys first, a bot that does not know a status the server gives answers Details with "the server refused", and fails every suggestion read and every page of the event list, until it is redeployed (#69).
- The bot handles no status it does not know: the Overview tab's group for one was dropped, since the generated client never lets it through (commit 67460fef).
- Each story that adds a status updates the bot with the contract: Going updated the Overview tab's groups, Can't make it and Withdraw its own status line, and the event list entry knows all four.
- Unknown statuses are handled unlike unknown roles and domain event types, which a client tolerates.
