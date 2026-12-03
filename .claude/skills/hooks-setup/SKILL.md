---
name: hooks-setup
description: Install the lefthook git hooks (Claude attribution strip, process-reference guard, typographic dash guard) and the Claude PreToolUse commit guard in a repo that lacks them, then commit that setup. Use from branch-setup once a worktree exists, when onboarding a repo, or when asked to set up git hooks or commit guards.
user_invocable: true
---

# hooks-setup

Makes a repo enforce, for every committer, the rules the writing skills only state: no Claude attribution in commit messages, no process references in source, no em or en dashes in staged lines. Uses lefthook (https://lefthook.dev), a single Go binary with a `lefthook.yml` config, so the same setup works in any language.

Templates live in this skill's `templates/` directory. Copy them; do not retype them.

## Preconditions

Run inside a worktree on the feature branch, with the working tree clean of unrelated changes. This skill commits what it installs.

## 1. Detect

Check, in the repo root:

- `command -v lefthook`. If the binary is missing, install it with `brew install lefthook` on macOS; elsewhere follow the install page and say which method was used. Ask before installing when no package manager is available.
- `git config core.hooksPath`. If it is set to anything other than empty or `.lefthook`, another hook manager (husky, a `.githooks/` dir) already owns this repo. Stop and ask the user whether to migrate to lefthook or leave the repo alone. Never let `lefthook install` silently take over.
- `lefthook.yml`, the four scripts under `.lefthook/`, `.lefthook/process-ref-patterns.txt`, `.claude/settings.json`, and `.claude/hooks/commit-ref-guard.sh`.

If everything is present, run `lefthook install` (idempotent) so this clone is activated, and stop. Nothing to commit.

## 2. Install what is missing

- No `lefthook.yml`: copy `templates/lefthook.yml`.
- `lefthook.yml` exists but lacks any of the three commands (`strip-claude-attribution`, `process-references`, `typographic-dashes`): add the missing command blocks under the right hook key. Keep every existing command untouched.
- Copy the missing files from `templates/.lefthook/` and `templates/.claude/`, and `chmod +x` every `.sh`.
- `.claude/settings.json` exists already: merge the PreToolUse entry from the template into it instead of overwriting.
- Run `lefthook install`.

Wire activation for future clones:

- `package.json` present: add `lefthook install` to the `prepare` script (append with `&&` if one exists).
- Otherwise add one line to the repo's setup section in README or CONTRIBUTING: run `lefthook install` after cloning.

## 3. Verify each hook

All from the repo root, with nothing else staged:

1. `lefthook run pre-commit` exits 0 with an empty index.
2. Write a scratch file containing the line `see AC1 for details`, stage it, and confirm `lefthook run pre-commit` fails naming the file and line. Unstage and delete the scratch file.
3. Same with a line containing an em dash; the `typographic-dashes` command must fail. Unstage and delete.
4. Write a scratch message file ending in a `Co-Authored-By: Claude <noreply@anthropic.com>` trailer, run `.lefthook/strip-claude-attribution.sh <file>`, and confirm the trailer is gone. Delete the scratch file.

A hook that does not fail its negative test is not installed. Fix it before committing.

## 4. Commit

One commit containing only the files this skill created or modified:

    chore: add lefthook git hooks and Claude commit guard

The commit itself runs through the freshly installed hooks, which is the last verification.

## 5. Report

- Which hooks were already present and which were added.
- Whether the lefthook binary was installed on this machine.
- How activation was wired for future clones.
- The commit SHA, or "nothing to commit".

## Patterns file

`.lefthook/process-ref-patterns.txt` ships with acceptance-criteria and decision-log patterns only. If the repo's team uses a tracker whose keys must stay out of source (for example `PROJ-123`), add `\bPROJ-[0-9]+\b` to that file in the same commit; the guard reads it live. Do not add a generic `[A-Z]+-[0-9]+` pattern: it matches `UTF-8`, `SHA-256`, and `ISO-8601`.
