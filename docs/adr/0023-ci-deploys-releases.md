# 0023. CI deploys releases; Coolify's auto deploy stays off

Date: 2026-12-03 · Status: Accepted

## Context

The first design already had a push to `main` that passes CI trigger Coolify's deploy for the services whose paths changed (commit c5f68d86). Coolify's own auto deploy deploys on every push, before CI has passed (commit 5a1096ee). Coolify cannot be given a commit to deploy, only its branch's tip, and every deploy must be forced, since it tags this SHA-256 repository's images `:HEAD` ([ADR 0022](0022-deploy-with-self-hosted-coolify.md), #45).

## Decision

CI's `release` job deploys a push to `main` once every check passed: for each service whose paths changed since its last deploy, recorded as a GitHub deployment, it starts a forced deploy through Coolify's API and waits for it to run healthy, server first. Coolify's auto deploy stays off on every resource. The Coolify API token CI uses (abilities `deploy` and `read`, limited to the project's production environment) is the secret `COOLIFY_DEPLOY_TOKEN` of the `production` environment, which only `main` can use (#45, `tools/deploy/README.md`).

Rejected (#45):

- A separate `workflow_run` workflow: it runs only from `main`'s copy and cannot be exercised before a merge; a job in `ci.yml` runs on the same run and commit as the checks.
- Recording the last deploy as the push's `before` commit, which forgets failed, cancelled or replaced runs; as a git ref, which needs `contents: write`; or from the Actions run history.
- Bash and bats for the tool, weaker for testing HTTP fakes and timers than a TypeScript package gated like the others.

## Consequences

- Nothing reaches production without a green CI run.
- Deploy order is enforced by the job ([ADR 0024](0024-deploy-the-server-before-its-clients.md)).
- Before each stage the job checks that `main` still points at the released commit, and reads it again after each deploy: if it moved, the run warns and succeeds, and the newer push's run deploys, so no deploy ships commits whose checks have not passed (#45, commit e1164472, `tools/deploy/README.md`).
- A failed deploy leaves the old container serving, and the next green push redeploys every service whose record lags (#45).
- A test-only change redeploys its service, since the watched paths are whole folders rather than each image's file allowlist, which would drift (#45).
