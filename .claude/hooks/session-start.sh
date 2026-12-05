#!/usr/bin/env bash
# Claude Code SessionStart hook: in a cloud session, makes sure the Docker
# daemon runs and the compose.yaml db service is healthy, so the server tests
# and the pre-push gate can run as soon as the session starts.
#
# The environment's setup script cannot do this: it runs only when a container
# is built, and dockerd does not survive a worker restart. This hook runs at
# every session start, resume, /clear and compaction instead, so a container
# whose daemon died is brought back the next time the session resumes. It
# does not run between turns of a live session.
#
# On a developer's machine Docker is their business, so outside a cloud
# session (CLAUDE_CODE_REMOTE is not "true") it does nothing at all.
#
# Claude Code adds the hook's stdout to the session's context, so stdout gets
# one short line and everything else goes to the log file. The hook never
# blocks the session: every failure ends with exit 0 and a warning naming the
# manual commands. It is synchronous on purpose, so the first test run does
# not race it; when everything already runs it only checks and prints.
#
# It relies on docker, coreutils, util-linux and bash only: no mise, vp or
# profile scripts, which may not be set up yet when a session starts.
set -uo pipefail

if [ "${CLAUDE_CODE_REMOTE:-}" != "true" ]; then
  exit 0
fi

log_file=/tmp/janus-session-start.log
dockerd_log=/tmp/dockerd.log
lock_file=/tmp/janus-session-start.lock

# The whole run stays inside this many seconds, below the timeout the hook is
# registered with in .claude/settings.json, so Claude Code never kills it
# halfway and every outcome still reaches the session as a message. Each wait
# below takes its bound from what is left of it.
budget=180
dockerd_wait=30
# Seconds timeout(1) allows the compose run after its TERM before it kills,
# and seconds kept back for the health check after it.
kill_grace=5
final_check=15

# The repository root: Claude Code names it, and the script sits two folders
# below it when run by hand.
root="${CLAUDE_PROJECT_DIR:-$(cd "$(dirname "$0")/../.." && pwd)}"

# Keep the hook's stdout on fd 3 for the one-line summary and send everything
# else, from this script and from every command it runs, to the log. A hook
# run by another user cannot append to a log root created, so it gets a log
# of its own; stdout must stay one line whatever happens.
exec 3>&1
if ! { : >>"$log_file"; } 2>/dev/null; then
  log_file="/tmp/janus-session-start.$(id -u).log"
fi
exec >>"$log_file" 2>&1 || exec >/dev/null 2>&1

log() {
  printf '%s [%s] %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$$" "$*"
}

remaining() {
  echo $((budget - SECONDS))
}

manual_steps="Start them by hand: dockerd > $dockerd_log 2>&1 & then, from the repository root, docker compose up -d --wait db"

warn() {
  log "WARNING: $1"
  echo "WARNING: $1 The server tests and the pre-push gate need them. $manual_steps (log: $log_file, dockerd log: $dockerd_log)." >&3
  exit 0
}

log "session start hook: begin (repository root $root)"

# compose.yaml, and with it the project name, is read from here.
if ! cd "$root"; then
  warn "Could not enter the repository root $root, so Docker and the compose db service were not checked."
fi

if ! command -v docker >/dev/null; then
  warn "The docker command is missing, so Docker and the compose db service are not running."
fi

# Two sessions, or a resume racing a compaction, may run this at once. The
# lock keeps them from starting two daemons. A hook waiting here still keeps
# to the budget, and finds everything ready once the other one is done.
# flock needs only a read descriptor, so a lock file another user created
# still works.
touch "$lock_file" 2>/dev/null
if ! exec 9<"$lock_file"; then
  warn "Could not open the lock file $lock_file, so Docker and the compose db service were not checked."
fi
log "waiting for the lock $lock_file"
if ! flock --wait "$(remaining)" 9; then
  warn "Another session start hook held $lock_file too long, so Docker and the compose db service were not checked."
fi

# Bounded, because a daemon that hangs would otherwise hang the session too.
docker_ready() {
  timeout 5 docker info >/dev/null 2>&1
}

# Healthy means the db container runs and its healthcheck passes, which is
# what the tests need; a running container may still be initialising.
compose_db_healthy() {
  local id
  id=$(timeout 10 docker compose ps --quiet db 2>/dev/null)
  [ -n "$id" ] || return 1
  [ "$(timeout 5 docker inspect --format '{{.State.Status}} {{.State.Health.Status}}' "$id" 2>/dev/null)" = "running healthy" ]
}

success() {
  log "session start hook: $1"
  echo "$1 (log: $log_file, dockerd log: $dockerd_log)." >&3
  exit 0
}

ready_message="Docker and the compose db service are ready"

# The fast path, taken by most resumes: everything already runs.
if docker_ready && compose_db_healthy; then
  success "$ready_message"
fi

if ! docker_ready; then
  if pgrep -x dockerd >/dev/null; then
    log "dockerd runs but does not answer yet; waiting for it"
  elif [ "$(id -u)" != 0 ]; then
    warn "The Docker daemon is not running and this hook is not root, so it did not start dockerd."
  else
    # setsid and nohup detach the daemon from the hook's process group, which
    # Claude Code ends with the hook. It must not inherit the hook's stdout
    # (fd 3), which would keep Claude Code waiting for the hook to finish, nor
    # the lock (fd 9), which would block every later hook.
    log "starting dockerd, logging to $dockerd_log"
    setsid nohup dockerd >>"$dockerd_log" 2>&1 </dev/null 3>&- 9>&- &
    # Without job control the background child is no group leader, so setsid
    # and nohup both exec in place and this is the daemon's own PID.
    started_pid=$!
  fi

  wait_until=$((SECONDS + dockerd_wait))
  if [ "$wait_until" -gt "$budget" ]; then
    wait_until=$budget
  fi
  until docker_ready; do
    # A daemon that exits at once (a bad config, no permission for its data
    # root) will not answer, so there is no point waiting out the bound.
    if [ -n "${started_pid:-}" ] && ! kill -0 "$started_pid" 2>/dev/null; then
      warn "dockerd exited right after it was started, so the compose db service is not running."
    fi
    if [ "$SECONDS" -ge "$wait_until" ]; then
      warn "The Docker daemon did not become ready, so the compose db service is not running."
    fi
    sleep 1
  done
  log "docker answers after ${SECONDS}s"
fi

# The repository's pre-push step already knows how to bring the db service up
# and when another Postgres on the port should be used instead. The bound
# keeps a slow image pull or a stuck daemon from holding the session.
compose_bound=$(($(remaining) - kill_grace - final_check))
if [ "$compose_bound" -le 0 ]; then
  warn "The session start hook ran out of time before it could start the compose db service."
fi
log "running .lefthook/ensure-postgres.sh with a ${compose_bound}s bound"
timeout --kill-after="$kill_grace" "$compose_bound" "$root/.lefthook/ensure-postgres.sh"
status=$?
log ".lefthook/ensure-postgres.sh exited with $status after ${SECONDS}s in total"
if [ "$status" -ne 0 ]; then
  warn "Docker runs, but the compose db service did not become healthy."
fi

if compose_db_healthy; then
  success "$ready_message"
fi
success "Docker is ready; another Postgres listens on 127.0.0.1:5432 and the tests use it, so the compose db service was not started"
