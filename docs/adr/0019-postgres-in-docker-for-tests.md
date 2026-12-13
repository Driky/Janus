# 0019. Tests run against Postgres in Docker, not Testcontainers

Date: 2026-12-03 · Status: Accepted

## Context

Integration tests run against a real Postgres, locally on every pre-push and in CI.

## Decision

Postgres in tests runs in Docker: Docker Compose locally, a service container in CI. Both use the same pinned `postgres:19` image, so tests hit the same version as production. `docker compose up -d db` starts it once and it stays up.

Testcontainers was set aside: the Ecto SQL sandbox already isolates each test in a rolled-back transaction, so a container per run adds 3 to 5 s of startup to every pre-push without adding isolation.

## Consequences

- The compose service restarts unless stopped, so it is started once and stays up, and its health check runs `pg_isready` over TCP, since the image's temporary first-run server answers on the Unix socket before the real server is up (#5, commit b20207af).
- The CI service container copies the image reference, checked by a CI drift check, rather than deriving it from `compose.yaml` at run time (#11).
- Ecto creates the databases, not compose: CI service containers start before checkout, so they cannot mount init scripts (#5).
- One long-lived database serves every run; how it is pinned and shared is in [ADR 0028](0028-pin-the-postgres-image-by-digest.md) and [ADR 0029](0029-per-checkout-databases.md).
