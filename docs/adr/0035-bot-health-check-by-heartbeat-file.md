# 0035. The bot's health check is a heartbeat file checked by a command

Date: 2026-12-05 · Status: Accepted

## Context

The bot listens on no port, so there is nothing to probe. Nostrum's connected state alone, or a heartbeat sent before a close, still reads as connected during a reconnect loop Discord refuses: Nostrum resets the acknowledgement time on every reconnect, so with a simpler rule a reconnect loop after a token was revoked looked healthy (#34). Coolify's command health check field refuses quotes, pipes, `&&` and `$(...)` (#34).

## Decision

The bot touches `/tmp/janus-bot-healthy` every 10 seconds while connected to Discord's gateway (a heartbeat sent and acknowledged in the last two heartbeat intervals, on a gateway connection the previous check saw too). `janus-bot-healthcheck`, a script in the image that both the image's `HEALTHCHECK` and Coolify's command health check run by that one word, fails once the file is missing or over a minute old.

Rejected (#34):

- An HTTP endpoint on localhost: one more listener.
- `bin/bot eval` or rpc: they cannot reach the VM with Erlang distribution off.
- The container running as the only signal: it cannot tell a disconnected bot from a working one.

## Consequences

- The health check sets no start interval, which an older builder refuses.
- A rolling deploy waits for the new bot to connect (about 70 seconds on a first boot), and a resume costs one or two failed probes (#34).
- During a rolling deploy the old and new bots overlap for up to about 70 seconds; stop-then-start was rejected, since it means downtime and leaves no bot running if the new container fails (#34).
- Unhealthy is a signal only, since neither Docker nor Coolify restarts an unhealthy container (see `apps/bot/README.md`, Health check); recovery from an unhealthy bot was left as a follow-up (#34).
- Some failures are seen late: a connection that hangs after the websocket upgrade looks healthy for up to about 137 seconds after the last heartbeat (#34).
