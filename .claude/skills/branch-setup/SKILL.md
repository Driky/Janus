---
name: branch-setup
description: Start work on a change - branch naming, parent branch sync, worktree creation, and git hooks. Use before writing any code for a story or fix, when asked to create a branch, or when about to switch branches in a primary clone.
user_invocable: true
---

# branch-setup

## Cloud sessions: no worktree

Check `CLAUDE_CODE_REMOTE`. When it is set, the session runs in its own cloud
container with its own clone, so there is nothing to isolate from:

- Gather, sync the parent, and name the branch as below.
- Create the branch in the existing clone:
  `git checkout -b <type>/<slug> origin/<parent>`.
- Skip the "Worktree: always" section entirely. Do not create a worktree or
  reinstall dependencies.
- Invoke the `hooks-setup` skill, as the last step below says.

If you cannot tell whether the session is a cloud session, ask the user.

## Gather (ask, never guess)

1. The change type: `feat` or `fix` (`chore`, `refactor`, or `docs` when the
   work is genuinely one of those).
2. A short slug: 2 to 4 kebab-case words naming the change, with no ticket
   IDs or other process references.
3. The parent branch. Usually the repo's default branch; `develop` when the
   repo follows GitFlow. Confirm with the user.

## Sync the parent first

Run `git -C <repo> fetch origin` and base the new branch on the fresh
`origin/<parent>` ref (pull first if the local parent branch itself will be
used as the base).

## Branch naming

`<type>/<slug>`, for example `feat/export-csv-report` or
`fix/empty-name-crash`.

## Worktree: always (local sessions)

Work never happens on the primary clone's checkout. Every change gets its own
worktree, even a small fix: the primary clone stays on its parent branch, and
several sessions can work the same repo without stepping on each other.

Path: `~/workspace/worktrees/<repo-name>/<slug>`
(example: `~/workspace/worktrees/my-api/export-csv-report`)

    git -C <repo> fetch origin
    git -C <repo> worktree add \
      -b <type>/<slug> \
      ~/workspace/worktrees/<repo-name>/<slug> origin/<parent>

Then:

- Use the EnterWorktree tool so the session operates inside the worktree.
- Per-worktree setup: worktrees get their own dependency directories
  (`node_modules`, `.venv`, vendor). Run the repo's install command
  (`npm install`, `uv sync`, or whatever its README names) inside the worktree
  before running anything.
- Invoke the `hooks-setup` skill. It checks for the lefthook git hooks and the
  Claude commit guard, installs whatever is missing, and commits that setup on
  the new branch before any feature work starts.
