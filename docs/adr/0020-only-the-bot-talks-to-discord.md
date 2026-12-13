# 0020. Only the bot talks to Discord; the server never knows Discord exists

Date: 2026-12-03 · Status: Accepted

## Context

Domain events must turn into Discord messages, posts and edits. Either the server or the bot could make those calls.

## Decision

Only the bot talks to Discord; the server publishes domain events and never knows Discord exists. Discord to bot is the gateway WebSocket via Nostrum, bot to Discord is Discord REST via Nostrum.

## Consequences

- Discord stays an adapter at the edge: Discord Integration is an anti-corruption layer, and no Discord type crosses inward. The server still stores Discord identifiers as data (a Person's Discord account, the server settings Discord Integration owns), but never calls Discord.
- One process owns the bot token's rate limits.
- Another chat platform can subscribe later without server changes.
