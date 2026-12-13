# 0017. CI runs the same lefthook commands as the local hooks

Date: 2026-12-03 · Status: Accepted

## Context

Local hooks can be skipped with `--no-verify`.

## Decision

CI runs the same lefthook commands as the hooks.

## Consequences

- A skipped hook is caught before merge, by the very same checks. Each CI job runs its app's part of the pre-push gate, `vp exec lefthook run pre-push --force --job <app>`, instead of listing the checks, and contract drift runs as its own lefthook job (commit 3cc4296c, #26).
- CI has no path filters: a required check skipped by a workflow path filter stays pending for ever, and the generated clients tie the apps together anyway (#11).
- Skipping the heavy pre-push gate with `--no-verify` is safe for that reason (#26).
