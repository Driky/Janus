# 0018. The bot is an independent process that reaches the server only over HTTP

Date: 2026-12-03 · Status: Accepted

## Context

The bot and the server are both Elixir, so the bot could call the server's modules directly. The bot may later need its own host.

## Decision

The bot is an independent release. It shares no code with the server except the generated Elixir client, and reaches the server only over HTTP.

## Consequences

- Moving it to its own host is a config change: the server's base URL and an API token, its own ([ADR 0034](0034-one-api-token-per-client.md)).
- The bot calls the server through the same contract as the web app ([ADR 0010](0010-openapi-spec-is-the-single-contract.md)); the HTTP transport of `packages/client_ex` was left to the first story where the bot calls the server (#17).
- It is deployed as its own Coolify resource ([ADR 0022](0022-deploy-with-self-hosted-coolify.md)), after the server ([ADR 0024](0024-deploy-the-server-before-its-clients.md)).
