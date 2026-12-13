# 0031. The server listens on IPv4 only, never publishes its port, and treats a request without `X-Forwarded-Proto` as internal

Date: 2026-12-04 · Status: Accepted

## Context

Traefik, Coolify's proxy, terminates HTTPS and reaches the server over the Docker network, passing the scheme the client used in `X-Forwarded-Proto`. The bot and the web app call the server over plain HTTP on that network. With `force_ssl` as first configured, the server redirected those internal calls to HTTPS, so the deployed web app, and later the bot, would always have seen the server as down (#135, epic-wide review).

Phoenix generates a bind to the IPv6 wildcard, which fails with `eafnosupport` on hosts without IPv6 support. The fix first blamed Coolify's Docker networks (commit 84edf430); the stated reason was then corrected to the host's IPv6 support (commit 9a527d4c), seen in the build sandbox and not verified on the Coolify host (#13).

## Decision

The server listens on IPv4 only (`0.0.0.0`), all it needs since Traefik and the other containers reach it over the Docker network's IPv4. A request without `X-Forwarded-Proto` counts as internal and is not redirected to HTTPS, and `/health`, which the container health check calls over plain HTTP, is never redirected; HSTS stays on HTTPS responses (#135, `apps/server/README.md`). That is safe only while the proxy is the one way in from outside, so the server never publishes its port, and Coolify's Traefik stays on 2.11.9, 3.1.3 or later, since older releases let a client drop the `X-Forwarded` headers by listing them in its `Connection` header (CVE-2024-45410, `apps/server/README.md`).

## Consequences

- Internal clients reach the server over plain HTTP; external requests are forced to HTTPS.
- Publishing the port would expose a path that skips the HTTPS redirect: a browser reaching `http://<host>:4000` directly would be served plain HTTP, with no redirect and no HSTS (`apps/server/README.md`).
- Both conditions live outside this repository (the Coolify resource's port mapping, the host's Traefik version) and were checked on the host at the first deploy (#13).
