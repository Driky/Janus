# 0022. Deploy with self-hosted Coolify, one resource and one Docker image per service

Date: 2026-12-03 · Status: Accepted

## Context

Janus runs on our own host, with the bot possibly moving to a second host later ([ADR 0018](0018-bot-is-an-independent-process.md)). The host also runs other services; how it is set up (proxy, certificates, the services sharing it) is documented in the `Driky/homelab` repo, not here (PR #150).

## Decision

Coolify, self-hosted on our host, deploys every service from the monorepo as its own Docker image. Each service gets its own Coolify resource. Postgres is a Coolify database resource on the internal network only, with no public port (#4). Janus has a Postgres instance of its own rather than one shared with the host's other apps, so it can be upgraded, backed up and restored on its own (#4).

Coolify reads the repository through a read-only deploy key rather than a Coolify GitHub App, since Coolify had no private source for the repository (#13).

## Consequences

- The bot can later move to a second host that Coolify manages over SSH, with no change to the code.
- Secrets live in Coolify's environment variables, never in the repo.
- Coolify's Traefik owns ports 80 and 443 on the host and gets Let's Encrypt certificates through the Cloudflare DNS challenge (#2, PR #150).
- With a deploy key, Coolify's own auto deploy on push is unavailable, which suits releases deployed by CI (#13, [ADR 0023](0023-ci-deploys-releases.md)).
- Coolify 4.7.10 reads commit IDs as 40-character SHA-1 only, so it records every commit of this SHA-256 repository as `HEAD` and tags every image `:HEAD`: a deploy without `force` would find the previous image and run the old code again, so every deploy is forced, and Coolify cannot be given a commit to deploy, only a branch tip (#13, #45, `tools/deploy/README.md`).
- Several later choices follow from Coolify's behaviour ([ADR 0027](0027-coolify-auto-update-off.md), [ADR 0032](0032-migrate-in-the-new-container.md), [ADR 0033](0033-server-network-alias.md), [ADR 0023](0023-ci-deploys-releases.md), [ADR 0035](0035-bot-health-check-by-heartbeat-file.md)).
