#!/usr/bin/env bash
# pre-push hook, before the server tests: makes sure Postgres accepts
# connections on 127.0.0.1:5432, where the test config looks for it.
#
# Any Postgres listening there will do: the compose.yaml db service, which
# every clone and worktree shares, or the service container in CI. When
# nothing listens, it starts the db service and waits for its healthcheck.
set -uo pipefail

host=127.0.0.1
port=5432

listening() {
  # bash opens a TCP connection for the /dev/tcp path; no client tools needed.
  (exec 3<>"/dev/tcp/$host/$port") 2>/dev/null
}

if listening; then
  echo "Postgres is listening on $host:$port."
  exit 0
fi

# compose.yaml sits in the repository root, the parent of this folder.
root="$(dirname "$0")/.."

echo "Nothing listens on $host:$port; starting Postgres with: docker compose up -d --wait db"
if (cd "$root" && docker compose up -d --wait db); then
  exit 0
fi

{
  echo "Could not start Postgres, so the server tests cannot run."
  echo "Start it from the repository root with: docker compose up -d --wait db"
  echo "If another program holds port $port, stop it first."
} >&2
exit 1
