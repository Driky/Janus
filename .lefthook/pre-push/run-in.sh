#!/usr/bin/env bash
# pre-push hook: runs one check of the gate in a folder of the repository.
# Usage (from lefthook.yml): script: run-in.sh, args: <folder> <command...>
#
# The checks are lefthook scripts rather than `run` commands because, in
# pre-push, lefthook skips a `run` command when it finds no pushed file to
# match: on a push whose commits only delete files, for example, it would
# skip the whole gate. lefthook never skips a script for that reason.
#
# git exports GIT_DIR and other variables to a hook that runs in a linked
# worktree. A check that inherited them would point every git command it
# runs at this repository, even in a folder of its own: the tests that build
# throwaway repositories (`git init`, `git commit`) would commit to the
# pushed branch, replace its index and set core.bare in the shared config.
# Unsetting them lets git find the repository from the folder each command
# runs in, as it does when the gate runs by hand or in CI.
set -euo pipefail

# shellcheck disable=SC2046
unset $(git rev-parse --local-env-vars)

cd "$1"
shift
exec "$@"
