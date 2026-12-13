# 0029. Database names carry the checkout's folder name and a hash of its path

Date: 2026-12-04 · Status: Accepted

## Context

Every clone and worktree shares one local Postgres on `127.0.0.1:5432`: the compose project name is fixed, so they share one container and volume instead of fighting over the port (#5). The databases were first named `janus_dev` and `janus_test` for all of them, so a branch's migrations would leak into every other checkout (#135, epic-wide review).

## Decision

The dev and test database names carry the checkout's folder name and a hash of its path (`janus_test_janus_1a2b3c4d`), plus `_p<N>` under `MIX_TEST_PARTITION`, within Postgres's 63-byte limit for names (#135). The hash, not only the folder name, tells apart two checkouts in folders of the same name, which a test pins (#135).

## Consequences

- A branch's migrations never change the schema another branch tests against.
- Parallel pushes do not race on one database.
- Each new checkout gets new, empty databases; the old `janus_dev` and `janus_test` stayed in the `janus_pgdata` volume, to be dropped by hand (#5, #135).
