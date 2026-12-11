# api

Holds `openapi.json`, the single contract between the server and both clients. The server generates it with `open_api_spex`, and it is committed so that a change to the contract shows up in review. Never edit it by hand.

Regenerate it from `apps/server` with `mix api.gen`, which also regenerates both clients in `packages/` (see [API clients](../README.md#api-clients)); `mix api.spec` writes the spec alone. The output is deterministic: keys are sorted at every level, the JSON is indented and ends with a newline, so regenerating an unchanged spec produces no diff. CI relies on that: it runs `mix api.check`, which regenerates the spec and both clients and fails if any of them differs from the commit.

The document declares OpenAPI 3.0.0, the version `open_api_spex` 3.22.4 emits; see [Stack](../docs/design.md#stack).

## Errors and events

Every error status answers the `ErrorResponse`, `{"errors": {"detail": "..."}}`, but these: a `422` answers the `ValidationErrorResponse`, one entry per refused field with its JSON pointer, and `publishEvent`'s `409` answers the `PublishEventConflict`, the `ErrorResponse`'s shape with a machine-readable `errors.reason`: `not_a_draft` when the event is already published or cancelled (read it to show it as it is), `start_passed` when the draft's start has passed (the event stays a draft, and its start cannot be changed yet), `no_forum_channel` when its Discord server has no forum channel yet (a Discord server admin must run `/setup` there; the event stays a draft), checked in that order. `cancelEvent`'s `409` answers the `CancelEventConflict`, of the same shape: `already_took_place` once the event took place, is settling up or done (only an event that has not can be cancelled; a cancel of an event already cancelled answers `200` and records nothing). `declareInterest`'s `409` answers the `DeclareInterestConflict`, of the same shape: `not_published` for a draft its organizer sees (it takes no interest while it is a draft), `no_longer_open` once the event took place, is settling up, done or cancelled. `draftEvent`'s and `getDraftAgainDefaults`'s `409`s have conflict schemas of their own too (`DraftEventConflict`, `DraftAgainDefaultsConflict`). Each such schema is its operation's alone and lists only the reasons that operation gives, so the `ErrorResponse` stays as it is for every other operation.

The `Event` schema every event operation answers carries `forum_post`, the event's forum post reference (`EventForumPost`, null for a draft: `forum_channel_id`, fixed when the event is published, and `post_id`, null until the bot records the post it created), and `organizers` (`EventOrganizer`: `person_id`, `display_name`, and `discord_user_id`, null for a Person with no Discord account), beside `organizer_ids`, and `participation_counts`, how many participants the event has in each Participation status, counted when it is answered: so far `interested` only, 0 for a draft; the Going and Declined counts join with the stories that add those statuses. An organizer whose Person is gone (a merge of two Persons will leave one gone while events still name it) stays in `organizer_ids` and is left out of `organizers`, which the server logs, so `organizers` can be shorter than `organizer_ids`, even empty (`minItems` 0). The bot records the post it created with `recordEventForumPost` (`PUT /api/events/{event_id}/forum-post`), the bot's alone: the first post recorded wins, the same one again answers `200`, another `409` (see the server's [API contract](../apps/server/README.md#api-contract)). It also carries `place`, where the event takes place, null while none is set: no operation sets it yet.

`getPersonalEventView` (`GET /api/events/{event_id}/personal-view`, its `acting_person_id` required) answers the `PersonalEventView` of a Person: the `Event`, their own `participation_status`, null while they have no participation, and the `roster`, `RosterParticipant`s (`person_id`, `display_name`, `discord_user_id`, null for a Person with no Discord account, and `status`), in the order they joined the event, a participant whose Person is gone left out, which the server logs.

`findEventsByName` (`GET /api/persons/discord/{discord_user_id}/discord-servers/{discord_server_id}/events`, the bot's alone, its `name` optional) answers an array of at most 25 `EventListEntry`s, the events of the Discord server whose title contains the name that the member may see, newest drafted first: `event_id`, `title`, `status`, `mode`, `schedule`, null for an event with no start yet, and `participation_status`, the member's own, as `PersonalEventView` names it, null while they have none or no Person. It registers nobody.

`listEvents` (`GET /api/discord-servers/{discord_server_id}/events`, both clients', its `acting_person_id` required and naming a Person that exists, with an optional `older_than` or `newer_than` EventId, never both) answers an `EventListPage`: `events`, at most 25 `EventListEntry`s of the Discord server the Person may see, newest drafted first, each with their own `participation_status`, and `has_older` and `has_newer`, whether events lie beyond the page on either side. `older_than` gives the 25 drafted right before an event, `newer_than` the 25 right after it, still newest first.

## Domain events

The server publishes domain events (the bot turns them into Discord messages), and the spec describes them so that both clients get typed versions and the drift check covers them. `components.schemas.DomainEvent` is the envelope: a `oneOf` of one schema per domain event (today `RosterChanged`, `EventCancelled`, `EventDrafted`, `EventPublished`, `EventTookPlace` and `InterestDeclared`; `ServerWeb.Schemas.DomainEvent` holds the list), with a `discriminator` on `type` whose `mapping` names each one's schema. `GET /api/domain-events` (`streamDomainEvents`) carries them as server-sent events: its `200` response is `text/event-stream` with the `DomainEvent` schema, the schema of each stream message's `data`, since OpenAPI 3.0 cannot describe a stream message by message. Each stream message's `id` is the domain event's position in the outbox, an opaque token a client sends back unparsed, the `Last-Event-ID` header (a documented header parameter) resumes after one, `: keep-alive` comments arrive when the stream is quiet, and a stream message with an `id` and no `data` carries no domain event: it moves `Last-Event-ID` past domain events the server did not send, those whose type has no `DomainEvent` variant (see [Domain event stream](../apps/server/README.md#domain-event-stream)). A client keeps its position as a checkpoint on the server with `getConsumerPosition`, `saveConsumerPosition` and `resetConsumerPosition`, under its own name only (see [Checkpoints](../apps/server/README.md#checkpoints)). A client whose stream process crashes on one stream message reports it with `reportStreamCrash`; at the third crash in a row at one position the server parks that stream message and moves the client's checkpoint past it. A replay of a parked stream message a Janus admin asked for arrives on the stream as `event: replay`, with no `id`, its data a `ParkedStreamMessageReplay` (`components.schemas`, listed there since no operation returns it): the position, the replay number and the `DomainEvent` envelope. The client reports how it went with `reportParkedStreamMessageReplay`, echoing the replay number; the outcome of an earlier replay than the one asked for last gets `409` (see [Crash reports and parked stream messages](../apps/server/README.md#crash-reports-and-parked-stream-messages)). Every domain event has the same shape (`event_id` is the ID of the event being planned, the gathering):

```json
{
  "type": "RosterChanged",
  "id": "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b",
  "occurred_at": "2026-12-05T10:00:00Z",
  "data": {"event_id": "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"}
}
```

| Field | Meaning |
| --- | --- |
| `type` | Which domain event this is: a single-value enum equal to its schema's name, and the discriminator |
| `id` | A UUID unique to this domain event and the same on every delivery of it: the key a consumer deduplicates on, since delivery is at least once |
| `occurred_at` | When the change happened, an RFC 3339 date-time |
| `data` | The domain event's payload, a schema of its own (`RosterChangedData`, ...): IDs and plain facts only, since a consumer reloads what it needs |

All four fields are required, and neither the domain event nor its `data` allows other properties. The stream position, which a consumer resumes from, is not in the envelope: it belongs to the transport (it is the SSE `id`), while `id` belongs to the domain event.

`type` is the only way to tell domain events apart, and the server deploys before its clients, so a client can receive a type it does not know yet; it skips it. The Elixir client reports one as `:unknown_event_type` (see [packages/README.md](../packages/README.md#domain-events)).

The server's schemas are in `apps/server/lib/server_web/schemas`. `ServerWeb.Schemas.DomainEvent` holds the list of domain events, and the `oneOf`, the discriminator's mapping and the fields they all share derive from it. To add a domain event, say `EventRescheduled`:

1. Write its payload schema, `ServerWeb.Schemas.EventRescheduledData`, with `DomainEvent.data_schema/3`, which requires every property and closes the object: name it after the domain event with `Data` appended, and give it and each property a `description`.
2. Write its schema, `ServerWeb.Schemas.EventRescheduled`, with `DomainEvent.variant_schema/3`, given its name, a `description` and the payload module. The name is both the schema's title and its `type`.
3. Add its module to the list in `ServerWeb.Schemas.DomainEvent`.
4. Run `mix api.gen` from `apps/server` and commit the spec and both clients with the change. Nothing else is edited by hand: the Elixir client's `Janus.Client.DomainEvent` and the TypeScript union are regenerated from the spec.

open_api_spex reads the discriminator only on a schema typed `object`, which is why the envelope declares that type: casting against it then picks the domain event by `type` and rejects an unknown or missing one by name.
