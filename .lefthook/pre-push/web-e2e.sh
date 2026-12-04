#!/usr/bin/env bash
# pre-push hook: the Playwright smoke test of apps/web, which runs only when
# the commits being pushed change apps/web, and always when the gate is run
# by hand or in CI.
#
# lefthook passes git's pre-push arguments (the remote's name and URL) to a
# script that sets no args of its own, so they are present only on a real
# `git push`. The commits being pushed are those of HEAD that the branch's
# push destination (@{push}) does not have yet; deleted files count as a
# change. When the branch has no push destination yet (its first push), or
# git cannot compare, the test runs.
set -uo pipefail

run_e2e() {
  exec vp run web#e2e
}

if [ $# -eq 0 ]; then
  echo "Not run by git push: running the smoke test."
  run_e2e
fi

if ! destination=$(git rev-parse --verify --quiet '@{push}'); then
  echo "The branch has not been pushed yet: running the smoke test."
  run_e2e
fi

git diff --quiet "$destination...HEAD" -- apps/web
case $? in
  0)
    echo "The pushed commits do not change apps/web: smoke test skipped."
    exit 0
    ;;
  1)
    echo "The pushed commits change apps/web: running the smoke test."
    ;;
  *)
    echo "Could not compare with the push destination: running the smoke test."
    ;;
esac
run_e2e
