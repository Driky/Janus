#!/usr/bin/env bash
# pre-push hook: lints the GitHub Actions workflows with actionlint, which
# also runs shellcheck on every `run:` block, so a mistake in a workflow
# fails here instead of in a run on GitHub (where a job of main, such as
# the release, may first run after the merge).
#
# The official image ships actionlint with shellcheck and pyflakes at the
# versions it was tested with, so neither is installed on the machine or
# the runner. It is pinned by tag and digest like the Postgres image: the
# tag for the reader, the digest so the same build runs everywhere. To move
# it, take the newest release from https://github.com/rhysd/actionlint and
# read its digest with `docker buildx imagetools inspect rhysd/actionlint:<tag>`.
#
# The repository is mounted read-only and the container gets no network:
# actionlint only reads the workflow files.
set -euo pipefail

image="rhysd/actionlint:1.7.12@sha256:b1934ee5f1c509618f2508e6eb47ee0d3520686341fec936f3b79331f9315667"

repository="$(git rev-parse --show-toplevel)"
exec docker run --rm --network none \
  --volume "$repository:/repo:ro" --workdir /repo \
  "$image" -color
