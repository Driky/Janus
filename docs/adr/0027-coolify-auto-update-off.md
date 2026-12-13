# 0027. Coolify's auto-update is off

Date: 2026-12-03 · Status: Accepted

## Context

Coolify can update itself. It runs every Janus service ([ADR 0022](0022-deploy-with-self-hosted-coolify.md)). The first design pinned Coolify 4.7.6, but the host was installed with 4.7.10, the latest stable release at install time, and the design was corrected to match (#2, PR #150).

## Decision

Coolify is pinned (4.7.10 at the time) with auto-update off, so upgrades are deliberate (#2, PR #150).

## Consequences

- Coolify upgrades are a manual step, taken with its changelog in hand.
- Several choices rest on behaviour read in Coolify 4.7.10's source or observed on it, and an upgrade must check them again: the pre-deployment command running in the old container ([ADR 0032](0032-migrate-in-the-new-container.md), #13), the commit parser that records SHA-256 commits as `HEAD` and so forces every deploy (#13, [ADR 0023](0023-ci-deploys-releases.md)), the command health check field refusing quotes, pipes, `&&` and `$(...)` ([ADR 0035](0035-bot-health-check-by-heartbeat-file.md), #34), and the deploy endpoint taking POST only (#36, `tools/deploy/README.md`).
