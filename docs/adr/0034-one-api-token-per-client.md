# 0034. Each client of the server has its own API token

Date: 2026-12-05 · Status: Accepted

## Context

The bot and the web app both call the server's API, and only they may (#36). The first design named a single API token among the secrets (commit c5f68d86).

## Decision

Each client has its own API token (`BOT_API_TOKEN` and `WEB_API_TOKEN` on the server, `SERVER_API_TOKEN` on the bot and the web app, next to `SERVER_BASE_URL`), sent as `Authorization: Bearer <token>` on every route under `/api`; `/health` stays open (#36, `apps/server/README.md`).

Rejected: one list variable such as `API_TOKENS=bot:x,web:y`, a format to parse where one typo breaks every client (#36).

## Consequences

- One can be rotated or revoked without the other.
- The server knows which client calls, which later rules rely on: only the bot's token may state admin rights ([ADR 0041](0041-discord-server-admin-read-per-interaction.md)), and a consumer's checkpoint belongs to its own client.
- A third client needs a code change, one entry (#36).
- Rotating a token makes that client's requests fail with `401` between the server's deploy and the client's; accepting a current and a next token per client was left as a follow-up (#36, `apps/server/README.md`).
