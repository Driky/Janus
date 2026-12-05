#!/usr/bin/env bash
# Claude Code SessionStart hook: in a cloud session, puts the toolchain on the
# Bash tool's PATH and makes sure the Docker daemon runs and the compose.yaml
# db service is healthy, so the server tests and the pre-push gate can run as
# soon as the session starts.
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
# one short line and everything else goes to the log file. It is synchronous
# on purpose, so the first test run does not race it: it can hold session
# start for up to about three minutes, but it never stops the session from
# starting, since every failure ends with exit 0 and a warning naming the
# manual commands. When everything already runs it only checks and prints.
#
# A failed run is remembered for ten minutes in /tmp/janus-session-start.failed.
# Until then a run that does not find everything ready repeats the warning
# at once instead of trying again; deleting the file makes the next run try.
#
# It relies on bash, docker and dockerd, coreutils (date, dirname, id, nohup,
# rm, sleep, timeout, touch), grep and util-linux (flock, setsid) only, and
# on pgrep from procps when it is installed: no mise, vp or profile scripts,
# which may not be set up yet when a session starts.
set -uo pipefail

if [ "${CLAUDE_CODE_REMOTE:-}" != "true" ]; then
  exit 0
fi

log_file=/tmp/janus-session-start.log
dockerd_log=/tmp/dockerd.log
lock_file=/tmp/janus-session-start.lock
docker_pidfile=/var/run/docker.pid
failure_marker=/tmp/janus-session-start.failed

# The whole run stays inside this many seconds, below the timeout the hook is
# registered with in .claude/settings.json, so Claude Code never kills it
# halfway and every outcome still reaches the session as a message. Each wait
# below takes its bound from what is left of it, and so does every docker
# call, so none of them can carry the run more than a second or two past it.
budget=180
dockerd_wait=30
# Seconds timeout(1) allows the compose run after its TERM before it kills.
kill_grace=5
# Seconds kept back for the checks that follow a wait: the lock wait leaves
# room for the docker info, docker compose ps and docker inspect calls of the
# fast path, and the compose run leaves room for the health check after it.
fast_path=20
final_check=15

# For this many seconds after a failed run, the hook only checks whether
# everything runs by now and otherwise repeats the warning at once. A db
# that keeps failing would otherwise hold every resume, /clear and
# compaction for the whole budget again.
backoff=600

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

# To stderr, which goes to the log as well, so a log line written inside a
# command substitution is not taken for the output being captured.
log() {
  printf '%s [%s] %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$$" "$*" >&2
}

remaining() {
  echo $((budget - SECONDS))
}

# Runs a command for its own bound or for what is left of the budget,
# whichever is shorter, and not at all once the budget is spent. timeout puts
# the command in a process group of its own, which Claude Code does not end
# with the hook, so the command gets neither the hook's stdout (fd 3), which
# would keep Claude Code waiting, nor the lock (fd 9), which would block the
# next hook.
bounded() {
  local bound=$1 left
  shift
  left=$(remaining)
  if [ "$left" -lt "$bound" ]; then
    bound=$left
  fi
  if [ "$bound" -le 0 ]; then
    log "the ${budget}s budget is spent, so this was skipped: $*"
    return 124
  fi
  timeout --kill-after=1 "$bound" "$@" 3>&- 9>&-
}

# The commands to run by hand, the same the hook runs and README.md names.
# Once a daemon is known to run, the hint names the compose step alone:
# starting another dockerd would only fail on the pidfile or the socket and
# hide the real cause.
start_dockerd="dockerd >> $dockerd_log 2>&1 &"
start_db="docker compose up -d --wait --no-recreate db"
daemon_runs=false

manual_steps() {
  if [ "$daemon_runs" = true ]; then
    echo "Start the db service by hand from the repository root: $start_db"
  else
    echo "Start them by hand: $start_dockerd then, from the repository root, $start_db"
  fi
}

warn() {
  local message=$1 steps
  if [ "$(remaining)" -le 0 ]; then
    message="$message The hook used up its ${budget}s budget."
  fi
  steps=$(manual_steps)
  log "WARNING: $message"
  echo "WARNING: $message The server tests and the pre-push gate need them. $steps (log: $log_file, dockerd log: $dockerd_log)." >&3
  exit 0
}

# A warning about Docker or the db service, as opposed to one about the hook
# itself: the time is recorded, so the runs in the next minutes skip the slow
# steps (see backoff).
fail() {
  if ! date -u +%s >"$failure_marker"; then
    log "could not record the failure in $failure_marker"
  fi
  warn "$1"
}

# Prints the time of the last failed run while it is younger than the
# backoff, and fails otherwise. A marker that does not hold a time is ignored.
recent_failure() {
  local failed_at
  { read -r failed_at <"$failure_marker"; } 2>/dev/null || return 1
  case $failed_at in
    "" | *[!0-9]*) return 1 ;;
  esac
  [ $(($(date -u +%s) - failed_at)) -lt "$backoff" ] || return 1
  date -u -d "@$failed_at" +%H:%M:%S
}

log "session start hook: begin (repository root $root)"

# The environment's setup script puts mix, vp and the Node.js that vp pins on
# PATH through /etc/profile.d, which only login shells read. Claude Code's
# Bash tool does not start one, so without this the git hooks and the test
# commands find no toolchain. Claude Code applies every line a SessionStart
# hook appends to $CLAUDE_ENV_FILE to the session's later Bash commands. The
# file is per session, so this runs on every start, ahead of the Docker work
# and whatever comes of it. The lines are written unexpanded, so $HOME and
# $PATH are read when a command runs, and each is added only once, so a
# resume or a compaction does not repeat it.
# shellcheck disable=SC2016 # unexpanded on purpose, see above
toolchain_env=(
  'export PATH="$HOME/.local/share/vite-plus/bin:$HOME/.local/share/mise/shims:$HOME/.local/bin:$PATH"'
  'export LANG=C.UTF-8'
)
if [ -n "${CLAUDE_ENV_FILE:-}" ]; then
  for line in "${toolchain_env[@]}"; do
    if ! grep -qxF -- "$line" "$CLAUDE_ENV_FILE" 2>/dev/null; then
      if printf '%s\n' "$line" >>"$CLAUDE_ENV_FILE"; then
        log "added to $CLAUDE_ENV_FILE: $line"
      else
        log "could not write to $CLAUDE_ENV_FILE: $line"
      fi
    fi
  done
else
  log "CLAUDE_ENV_FILE is not set, so the toolchain was not put on PATH"
fi

# compose.yaml, and with it the project name, is read from here.
if ! cd "$root"; then
  warn "Could not enter the repository root $root, so Docker and the compose db service were not checked."
fi

if ! command -v docker >/dev/null; then
  fail "The docker command is missing, so Docker and the compose db service are not running."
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
lock_wait=$(($(remaining) - fast_path))
if [ "$lock_wait" -lt 0 ]; then
  lock_wait=0
fi
log "waiting up to ${lock_wait}s for the lock $lock_file"
if ! flock --wait "$lock_wait" 9; then
  warn "Another session start hook held $lock_file too long, so Docker and the compose db service were not checked."
fi

# Bounded, because a daemon that hangs would otherwise hang the session too.
# A refused socket is remembered: waiting will not change it, so the hook
# says so at once instead of waiting for a daemon that already runs. The
# match names the connection, since a user who may not read the client's
# config file gets a permission denied warning about that too.
socket_denied=false
docker_ready() {
  local error
  if error=$(bounded 5 docker info 2>&1 >/dev/null); then
    daemon_runs=true
    return 0
  fi
  log "docker info failed: $error"
  case $error in
    *"ermission denied while trying to connect"*) socket_denied=true ;;
  esac
  return 1
}

# Whether a dockerd process runs, answering or not. The pidfile names the
# daemon from early in its start; its PID counts only while that process is
# still a dockerd, since a PID left over from a crash may be reused.
# Without the pidfile, pgrep finds a daemon that writes it elsewhere, and
# without pgrep the process names under /proc are read directly, so a missing
# procps never reads as "no daemon".
dockerd_running() {
  local pid name comm
  if { read -r pid <"$docker_pidfile"; } 2>/dev/null && [ -n "$pid" ] &&
    { read -r name <"/proc/$pid/comm"; } 2>/dev/null && [ "$name" = dockerd ]; then
    return 0
  fi
  if command -v pgrep >/dev/null; then
    pgrep -x dockerd >/dev/null
    return
  fi
  for comm in /proc/[0-9]*/comm; do
    if { read -r name <"$comm"; } 2>/dev/null && [ "$name" = dockerd ]; then
      return 0
    fi
  done
  return 1
}

remove_stale_pidfile() {
  local pid name
  { read -r pid <"$docker_pidfile"; } 2>/dev/null || return 0
  if { read -r name <"/proc/$pid/comm"; } 2>/dev/null && [ "$name" = dockerd ]; then
    return 0
  fi
  if rm -f "$docker_pidfile"; then
    log "removed the stale $docker_pidfile, which named PID $pid (${name:-no such process}), not a dockerd"
  else
    log "could not remove the stale $docker_pidfile, which names PID $pid"
  fi
}

socket_unreachable() {
  if dockerd_running; then
    daemon_runs=true
  fi
  fail "The Docker socket refuses this user (uid $(id -u)): permission denied, so Docker and the compose db service could not be checked. Run the commands as root or as a member of the docker group."
}

# The ID of the db container while it runs, and nothing while it does not.
# Fails when docker compose could not tell, so that "not running" is only
# ever concluded from an answer.
compose_db_id() {
  bounded 10 docker compose ps --quiet db
}

# Healthy means the db container runs and its healthcheck passes, which is
# what the tests need; a running container may still be initialising.
db_healthy() {
  [ "$(bounded 5 docker inspect --format '{{.State.Status}} {{.State.Health.Status}}' "$1")" = "running healthy" ]
}

compose_db_healthy() {
  local id
  id=$(compose_db_id) && [ -n "$id" ] && db_healthy "$id"
}

# The same check .lefthook/ensure-postgres.sh makes: bash opens a TCP
# connection for the /dev/tcp path, and the bound covers a port that drops
# packets instead of refusing.
port_accepts() {
  bounded 2 "$BASH" -c 'exec 3<>/dev/tcp/127.0.0.1/5432'
}

success() {
  if ! rm -f "$failure_marker"; then
    log "could not remove $failure_marker"
  fi
  log "session start hook: $1"
  echo "$1 (log: $log_file, dockerd log: $dockerd_log)." >&3
  exit 0
}

ready_message="Docker and the compose db service are ready"

# The fast path, taken by most resumes: everything already runs. It comes
# before the backoff, so a fix made by hand since the last failure is seen.
if docker_ready && compose_db_healthy; then
  success "$ready_message"
fi

if failed_at=$(recent_failure); then
  warn "The last attempt to start Docker and the compose db service failed at $failed_at (UTC), so this hook did not try again; it retries $((backoff / 60)) minutes after a failure. To retry now, run \`rm -f $failure_marker && CLAUDE_CODE_REMOTE=true .claude/hooks/session-start.sh\` from the repository root."
fi

if [ "$daemon_runs" = false ]; then
  if [ "$socket_denied" = true ]; then
    socket_unreachable
  fi
  if dockerd_running; then
    log "dockerd runs but does not answer yet; waiting for it"
  elif [ "$(id -u)" != 0 ]; then
    fail "The Docker daemon is not running and this hook is not root, so it did not start dockerd."
  else
    # setsid and nohup detach the daemon from the hook's process group, which
    # Claude Code ends with the hook. It must not inherit the hook's stdout
    # (fd 3), which would keep Claude Code waiting for the hook to finish, nor
    # the lock (fd 9), which would block every later hook.
    # dockerd refuses to start while its pidfile names any live process,
    # without checking that the process is a dockerd. After a worker restart
    # the pidfile of the previous container survives, and its PID is soon
    # reused by another process in the fresh one, so the daemon would never
    # come back. dockerd_running has just found no dockerd, and dockerd writes
    # the pidfile itself once it runs, so a pidfile that names anything else
    # is stale.
    remove_stale_pidfile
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
    if [ "$socket_denied" = true ]; then
      socket_unreachable
    fi
    # A daemon that exits at once (a bad config, no permission for its data
    # root) will not answer, so there is no point waiting out the bound.
    # A dockerd that someone else started in the same moment also makes ours
    # exit at once, on its pidfile; that daemon is then waited for instead.
    if [ -n "${started_pid:-}" ] && ! kill -0 "$started_pid" 2>/dev/null; then
      started_pid=
      if dockerd_running; then
        log "the dockerd this hook started exited, but another dockerd runs; waiting for it"
      else
        fail "dockerd exited right after it was started, so the compose db service is not running."
      fi
    fi
    if [ "$SECONDS" -ge "$wait_until" ]; then
      fail "The Docker daemon did not become ready, so the compose db service is not running."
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
  fail "The session start hook ran out of time before it could start the compose db service."
fi
log "running .lefthook/ensure-postgres.sh with a ${compose_bound}s bound"
# Like the calls in bounded, it and its docker compose children run in a
# process group of their own, so they get neither fd 3 nor fd 9.
timeout --kill-after="$kill_grace" "$compose_bound" "$root/.lefthook/ensure-postgres.sh" 3>&- 9>&-
status=$?
log ".lefthook/ensure-postgres.sh exited with $status after ${SECONDS}s in total"
if [ "$status" -ne 0 ]; then
  fail "Docker runs, but the compose db service did not become healthy."
fi

# ensure-postgres.sh also succeeds when it leaves the port to another
# Postgres. That is reported only when it is confirmed: the db container does
# not run and the port accepts a connection. A docker compose ps that timed
# out, or a health check that flapped, says nothing either way.
if db_id=$(compose_db_id); then
  if [ -n "$db_id" ] && db_healthy "$db_id"; then
    success "$ready_message"
  fi
  if [ -z "$db_id" ] && port_accepts; then
    success "Docker is ready; another Postgres listens on 127.0.0.1:5432 and the tests use it, so the compose db service was not started"
  fi
fi
fail "Docker runs and .lefthook/ensure-postgres.sh succeeded, but the hook could not confirm that the compose db service is healthy or that another Postgres listens on 127.0.0.1:5432."
