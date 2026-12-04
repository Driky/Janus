#!/usr/bin/env bash
# pre-push hook, before the server tests: makes sure Postgres is ready on
# 127.0.0.1:5432, where the test config looks for it.
#
# The compose.yaml db service, which every clone and worktree shares, counts
# as ready once its healthcheck passes. An open port is not enough: Docker
# accepts connections on the published port as soon as the container runs,
# while Postgres may still be initialising or restarting. So when the db
# container runs, or nothing listens on the port, this starts the service if
# needed and waits for its healthcheck. --no-recreate keeps a branch whose
# compose.yaml differs from re-creating the container that every checkout
# shares. Any other Postgres listening on the port, while the db container
# does not run, is used as it is: the service container in CI, or one you
# run yourself.
set -uo pipefail

host=127.0.0.1
port=5432

# compose.yaml sits in the repository root, the parent of this folder.
root="$(dirname "$0")/.."

listening() {
  # bash opens a TCP connection for the /dev/tcp path; no client tools needed.
  (exec 3<>"/dev/tcp/$host/$port") 2>/dev/null
}

# The ID of the db container while it runs, healthy or not yet. Empty when
# it is stopped or missing, or when Docker is missing or its daemon is down.
running_compose_db() {
  (cd "$root" && docker compose ps --quiet db 2>/dev/null)
}

if [ -z "$(running_compose_db)" ] && listening; then
  echo "A Postgres other than the compose.yaml db service is listening on $host:$port; using it."
  exit 0
fi

echo "Waiting for the compose.yaml db service to be healthy: docker compose up -d --wait --no-recreate db"
if (cd "$root" && docker compose up -d --wait --no-recreate db); then
  exit 0
fi

{
  echo "Postgres is not ready, so the server tests cannot run."
  echo "Start it from the repository root with: docker compose up -d --wait db"
  echo "If another program holds port $port, stop it first."
} >&2
exit 1
