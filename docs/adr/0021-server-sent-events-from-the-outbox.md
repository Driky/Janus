# 0021. The server sends domain events to the bot as server-sent events fed by the outbox, typed in the OpenAPI spec

Date: 2026-12-03 · Status: Accepted

## Context

The bot reacts to domain events the server records ([ADR 0020](0020-only-the-bot-talks-to-discord.md)), and the OpenAPI spec is the single contract ([ADR 0010](0010-openapi-spec-is-the-single-contract.md)). OpenAPI 3.0 has no way to describe a stream beyond a plain response of type `text/event-stream` with prose for the framing (#43), and the design waits for AsyncAPI or OpenAPI 3.2 streaming to gain Elixir generator support.

## Decision

Bot to server is HTTP commands through the generated Elixir client; server to bot is server-sent events fed by the outbox. Each domain event is a schema in the OpenAPI spec, inside a `oneOf` envelope keyed by `type`, so both generators emit typed structs and the drift check covers them. The SSE transport is a thin hand-written layer that decodes into those types.

## Consequences

- The domain event payloads are part of the contract and its drift check. A throwaway domain event added to the spec flowed through `mix api.gen` into the Elixir structs and the TypeScript union with no hand edit (#27).
- `oapi_generator` generates only schemas an operation uses, so the Elixir client adds a generation step that makes every schema reachable ([ADR 0040](0040-generate-every-schema-in-the-elixir-client.md), #27).
- The stream is `GET /api/domain-events`, resumed with the SSE standard `Last-Event-ID` rather than an `?after=` parameter; `/api/events` was rejected because an Event is the gathering (#43).
- New outbox rows wake the stream over Phoenix PubSub, with a 5-second poll as the durable fallback; Postgres `LISTEN/NOTIFY` was rejected, since it needs a dedicated connection and PubSub after commit is enough on one node. With several server nodes, PubSub would need clustering or the poll carries the gap (#43).
- If AsyncAPI or OpenAPI 3.2 streaming gains Elixir generator support, the description can move there without changing payloads.
- The envelope, ordering, delivery and failure handling are later decisions ([ADR 0038](0038-domainevent-envelope.md), [ADR 0045](0045-read-the-outbox-by-transaction-horizon.md), [ADR 0047](0047-server-keeps-consumer-checkpoints.md)).
