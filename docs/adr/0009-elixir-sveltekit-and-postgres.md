# 0009. Elixir for the server and the bot, SvelteKit with TypeScript for the web app, Postgres for storage

Date: 2026-12-03 · Status: Accepted

## Context

Janus needs a server with a scheduler and an HTTP API, a Discord bot with a permanent gateway connection, a web app, and one relational database.

## Decision

Elixir runs the server (Phoenix) and the bot (Nostrum), SvelteKit with TypeScript runs the web app, and Postgres stores everything.

## Consequences

- The server and the bot share a language but no code beyond the generated client ([ADR 0018](0018-bot-is-an-independent-process.md)).
- Nostrum's last release was March 2025, so its maintenance is watched. Scaffolding the bot found compile warnings inside Nostrum that a later Elixir may turn into errors, the same risk (#6).
- Versions are pinned when scaffolding, then moved by Renovate or Dependabot. Which of the two is still open: the CI story added no `dependabot.yml` for that reason (#11), and no story sets either up (#148).
