# 0004. The web app is a second client of the application layer, not a bounded context

Date: 2026-12-03 · Status: Accepted

## Context

Janus has two user interfaces, the Discord bot and the web app. Either could be modelled as owning part of the domain.

## Decision

The web app is a second client of the same application layer as the bot, not a context of its own. One backend holds all the rules; the bot and the web app are thin clients of it, and the forum channel is a projection of its state.

## Consequences

- No rule lives in a client: both call the same commands and reads.
- The web app holds the views that do not fit Discord (availability grid, task board, uneven splits, audit log, settings), not different rules.
- Both clients reach the server through a generated client of one contract ([ADR 0010](0010-openapi-spec-is-the-single-contract.md)).
