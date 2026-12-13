# 0033. Clients reach the server through the network alias `janus-server`

Date: 2026-12-05 · Status: Accepted

## Context

The bot and the web app call the server on the internal Docker network, not through the public host and its proxy ([ADR 0031](0031-server-binds-ipv4-and-publishes-no-port.md)). Coolify gives the server's container a new name on every deploy, and its "consistent container name" setting, which would keep one, turns off rolling updates (commit 04b677fd, #13).

## Decision

The server's Coolify resource carries the network alias `janus-server` (`custom_network_aliases`), the stable name the bot and the web app call it by (`SERVER_BASE_URL=http://janus-server:4000`) (#13, commit 04b677fd).

## Consequences

- The bot and the web app share the server's Coolify destination network.
- Rolling updates stay on.
- Internal calls never pass through Cloudflare or Traefik, and carry no `X-Forwarded-Proto` (#13, [ADR 0031](0031-server-binds-ipv4-and-publishes-no-port.md)).
