# 0026. Preview deployments only for pull requests labelled `preview`

Date: 2026-12-03 · Status: Accepted

## Context

Coolify can deploy a preview of every pull request automatically. We want to try a change before merging it, but only when asked (#52).

## Decision

Previews deploy only for pull requests labelled `preview`. Coolify's automatic PR previews stay off; a GitHub Action on the `labeled` event calls Coolify's deploy API with the pull request number (`POST /deploy?uuid=<web app>&pr=<number>`), and later pushes redeploy only while the label is on. A label is used over a title tag because adding or removing it fires a clean event and leaves the title alone.

## Consequences

- Coolify removes the preview when the PR is merged or closed ([docs](https://coolify.io/docs/applications/ci-cd/github/preview-deploy)).
- Preview hostnames need a wildcard certificate, which the Cloudflare DNS challenge can issue (PR #150).
- Not built yet (#52, open).
