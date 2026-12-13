# 0028. Pin the Postgres image by tag and digest

Date: 2026-12-04 · Status: Accepted

## Context

Tests run against `postgres:19` locally and in CI ([ADR 0019](0019-postgres-in-docker-for-tests.md)), so that they hit the same version as production (#5).

## Decision

`compose.yaml` holds `postgres:19@sha256:...`, the one place to move it; the CI service container copies that reference (`docker compose config --images` prints it), and both change in the same commit (#5).

Rejected: a bare tag, because `postgres:19` moves with every minor release and base-image rebuild, so two machines pulling it weeks apart could test against different builds (#5).

## Consequences

- Every machine tests against the same build; moving it is an explicit commit.
- The pin covers the tests only. When it was made, the Coolify database resource ran the bare `postgres:19` tag, matching the pinned digest that day but tied to it by nothing; pinning production to the same reference was left to a deliberate choice (#5).
