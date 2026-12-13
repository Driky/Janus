# 0032. The server's image migrates in its start command, not in Coolify's pre-deploy command

Date: 2026-12-05 · Status: Accepted

## Context

The first design ran migrations as Coolify's pre-deploy command (commit c5f68d86, slicing S-013). Coolify 4.7.10's source shows that command runs before the new image is built, with `docker exec` into the container already running, and is skipped when none runs: the first deploy would migrate nothing, and every later deploy would run the previous image's migrations, one deploy late (#13, `apps/server/README.md`). Coolify's post-deployment command runs only after traffic has switched, and its failure is only a warning (#13).

## Decision

The image's start command migrates, then starts the server (`bin/server eval 'Server.Release.migrate()' && exec bin/server start`), so migrations run in the new container while the old one still serves until the new one is healthy. Coolify's pre-deploy command stays empty (#13, commit 34ee26d8).

## Consequences

- `Server.Release.migrate()` raises when the database cannot be reached or a migration fails, so the new container exits before it listens, never turns healthy, and the old one keeps serving (#13, `apps/server/README.md`).
- Old and new code overlap on the new schema, so a migration must be safe for the old code, or its effect on the old one stated (for example the Event version's CHECK, which makes the old server's commands that record a domain event about an Event fail until it stops, chosen over a domain event recorded without its version, which would leave its Event's numbering wrong for good).
- While the migrations run, PID 1 is `sh`, which ignores SIGTERM, so a `docker stop` then waits for Docker's timeout and kills the container; a transactional migration rolls back, but one with `@disable_ddl_transaction` must be safe to run again (#13, `apps/server/README.md`).
- A long migration counts toward Coolify's health check start period, which must be raised before deploying one (#13, `apps/server/README.md`).
- With several replicas, each would migrate when it starts, taking turns under Ecto's migration lock; the server runs one replica (#13, `apps/server/README.md`).
