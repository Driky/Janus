# 0016. lefthook is the only git hook manager

Date: 2026-12-03 · Status: Accepted

## Context

Vite+ ships its own staged-file hooks (`vp config`, `vp staged`), and the design already chose lefthook for the hooks of both languages.

## Decision

lefthook stays the only hook manager; Vite+'s own staged-file hooks are not installed, so the two never run twice. Pre-commit runs formatters on staged files only, so commits stay fast; pre-push runs the full gate in parallel per app.

## Consequences

- One place (`lefthook.yml`) lists every check.
- lefthook comes from the workspace, one locked version installed by `vp install`, not a global install; its npm install script is denied, since it would rewrite the shared git hooks on every install, so activating the hooks is an explicit setup step (#26).
- Every check runs on every push, with no per-app file filters except Playwright's, since the design asks for the full gate and the generated clients couple the apps (#26). Each check is a lefthook script, so a push that only deletes files, or touches only one app, still runs every app's checks (commits aaf6e5d5, d1b98e70).
- A push is blocked unless the clone is set up (Elixir dependencies, `vp install`, Postgres, Chromium when `apps/web` changed); expect 20 to 30 s warm, minutes on a cold clone (#26).
