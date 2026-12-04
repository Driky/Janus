#!/usr/bin/env bash
# pre-push hook: runs one check of the gate in a folder of the repository.
# Usage (from lefthook.yml): script: run-in.sh, args: <folder> <command...>
#
# The checks are lefthook scripts rather than `run` commands because, in
# pre-push, lefthook skips a `run` command when it finds no pushed file to
# match: on a push whose commits only delete files, for example, it would
# skip the whole gate. lefthook never skips a script for that reason.
set -euo pipefail

cd "$1"
shift
exec "$@"
