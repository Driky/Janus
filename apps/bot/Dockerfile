# The bot's production image: a `mix release` named bot. The build context is
# the repository root (Coolify's base directory is /), because the bot
# depends on the generated client in packages/client_ex by path;
# Dockerfile.dockerignore keeps the context to what this image needs. It
# builds only the bot and the client. See "Deployment" in README.md.
#
# Every download in the builder is verified (the Elixir checksum below,
# Hex's signed installs, rebar3's SHA-512, mix.lock's hashes and its commit
# of the Nostrum fork, the SHA-256 of dave's native library). The RUN steps
# that download over HTTPS take an optional build secret, ca_bundle, mounted
# over the system CA bundle for that step only. Coolify passes none, so the
# image's own bundle is used; it is there for building behind a proxy that
# re-signs TLS, with `--secret id=ca_bundle,src=<full CA bundle>`, and never
# ends up in a layer.

# Erlang/OTP 29.0.6, the version mise.toml pins, and the server's builder.
# The tag says which release this is; the digest pins the exact
# multi-platform image, so every build uses identical bits until the pin is
# moved on purpose. The image is built on Debian 13 (trixie), which the
# runner stage must match.
FROM erlang:29.0.6-slim@sha256:ba58d509e4b6af3fa490ee13112cdedd80c6dd3b6d4bee5fd60ae9dcc07766a5 AS builder

# git fetches Nostrum, a fork pinned by its commit in mix.exs and mix.lock.
RUN apt-get update \
  && apt-get install -y --no-install-recommends ca-certificates curl git unzip \
  && rm -rf /var/lib/apt/lists/*

# Elixir 1.20.3, the version mise.toml pins. No hexpm/elixir image pairs it
# with OTP 29.0.6, so the official precompiled release for OTP 29 is installed
# here instead, checked against the SHA-256 published with it
# (elixir-otp-29.zip.sha256sum on the GitHub release).
ENV ELIXIR_VERSION=1.20.3 \
  ELIXIR_SHA256=51f799b78374d569a5df659bdedeb0dd9ef8251230bcdaef00c533019086e625 \
  LANG=C.UTF-8
ENV PATH=/usr/local/lib/elixir/bin:$PATH
RUN --mount=type=secret,id=ca_bundle,target=/etc/ssl/certs/ca-certificates.crt,required=false \
  curl -fsSL -o /tmp/elixir.zip \
    "https://github.com/elixir-lang/elixir/releases/download/v${ELIXIR_VERSION}/elixir-otp-29.zip" \
  && echo "${ELIXIR_SHA256}  /tmp/elixir.zip" | sha256sum -c - \
  && unzip -q /tmp/elixir.zip -d /usr/local/lib/elixir \
  && rm /tmp/elixir.zip

# Hex 2.7.0 and rebar3 3.28.0, the versions CI installs
# (.github/actions/setup-elixir, which explains the rebar3 URL and checksum).
RUN --mount=type=secret,id=ca_bundle,target=/etc/ssl/certs/ca-certificates.crt,required=false \
  mix local.hex 2.7.0 --force \
  && mix local.rebar rebar3 https://builds.hex.pm/installs/1.18.4/rebar3-3.28.0-otp-29 --force --sha512 b51946058fbe4aa823185bfe27204be59be439982ac3a3e1dbd9f8260b9af046fcfdfbd9066283c3fbba5a2a45dc3570550c12a9a548daf223b80cac222a6d0f

# The repository's layout under /app, so the bot's path dependency,
# ../../packages/client_ex, resolves as in a checkout.
WORKDIR /app/apps/bot
ENV MIX_ENV=prod

# Dependencies first, so a change under lib/ reuses these layers. The
# client's mix.exs comes with the bot's, since the client's own dependencies
# (Req and what it uses) are the bot's too; the bot's mix.lock pins them all,
# and --check-locked fails the build when it does not match the two mix.exs.
# Hex trusts its own bundled CA list unless HEX_CACERTS_PATH names one, so it
# is pointed at the system bundle, the one the ca_bundle secret replaces.
COPY apps/bot/mix.exs apps/bot/mix.lock ./
COPY packages/client_ex/mix.exs /app/packages/client_ex/
RUN --mount=type=secret,id=ca_bundle,target=/etc/ssl/certs/ca-certificates.crt,required=false \
  HEX_CACERTS_PATH=/etc/ssl/certs/ca-certificates.crt mix deps.get --only prod --check-locked

# The compile-time config, before the dependencies compile against it. The
# client is left out here (--skip-local-deps): its code comes next, and
# `mix compile` builds it with the bot.
# Compiling dave, which Nostrum depends on for voice, downloads its
# precompiled native library for the image's architecture from its GitHub
# release, checked against the SHA-256 the Hex package carries (the bot
# uses no voice, but the release loads every module). Hence the CA bundle
# secret here too.
COPY apps/bot/config/config.exs config/
RUN --mount=type=secret,id=ca_bundle,target=/etc/ssl/certs/ca-certificates.crt,required=false \
  mix deps.compile --skip-local-deps

COPY packages/client_ex/lib /app/packages/client_ex/lib
COPY apps/bot/lib lib
RUN mix compile

# runtime.exs is read when the release starts, not at compile time, so a
# change to it only rebuilds the release. The runner's bot user does not own
# the release, so every file in it is made readable by all and writable by
# its owner only, whatever modes the checkout gave the copied files.
COPY apps/bot/config/runtime.exs config/
RUN mix release \
  && chmod -R a+rX,go-w _build/prod/rel/bot

# Debian 13 (trixie) slim, the release the builder's Erlang is built on, so
# the ERTS copied into the release finds the same libraries. The dated tag
# names the snapshot; the digest pins it. The server's runner.
FROM debian:trixie-20261123-slim@sha256:8aa5a7bf5a1955bddbe7d74fcdd0b91ab30e74362a8b73af672b0481b35b44a0 AS runner

# The runtime libraries the erlang image installs: what ERTS and its crypto
# library link against (libtinfo, libstdc++, libcrypto from libssl3t64) and
# libsctp1, which ERTS loads when it starts and warns about when missing.
# Plus CA certificates, which the server client verifies an https
# SERVER_BASE_URL against. Nostrum verifies Discord with the CA list of the
# certifi package inside the release instead. No curl: the health check
# script runs sh and find, from dash and findutils, which every Debian image
# has (they are Essential).
RUN apt-get update \
  && apt-get install -y --no-install-recommends \
    ca-certificates libsctp1 libssl3t64 libstdc++6 libtinfo6 \
  && rm -rf /var/lib/apt/lists/*

ENV LANG=C.UTF-8

RUN useradd --system --user-group --home-dir /app --shell /usr/sbin/nologin bot

# The release in /app belongs to root and the bot runs as the bot user,
# which can read it but not change it: a compromised bot process cannot
# persist by rewriting its own code or config, which stays as built until
# the next deploy. What the release writes at runtime goes to /tmp instead:
# RELEASE_TMP, where the start script would write a runtime config it
# reboots with, the crash dump, which Erlang writes to the working directory
# otherwise, and the health file (see HEALTHCHECK below).
# bin/bot resolves from here, the directory `docker exec` commands run in.
WORKDIR /app
COPY --from=builder /app/apps/bot/_build/prod/rel/bot ./
ENV RELEASE_TMP=/tmp \
  ERL_CRASH_DUMP=/tmp/erl_crash.dump

USER bot

# No Erlang distribution. The release turns it on by default, which starts
# epmd on port 4369 and a distribution listener on a random port, both on
# every interface of the Docker network, guarded only by the cookie baked
# into the image: anyone holding the image could connect and run code.
# Nothing here needs it; `bin/bot eval` does not use it, and `bin/bot
# remote` stops working.
ENV RELEASE_DISTRIBUTION=none

# No EXPOSE: the bot listens on no port. It connects out to Discord's
# gateway and REST API and to the server.

# The bot has no HTTP endpoint to probe, so the check is a command:
# janus-bot-healthcheck, from docker/ in the bot's folder, succeeds only when
# /tmp/janus-bot-healthy exists and was modified less than a minute ago.
# While the bot is connected to Discord's gateway, its HealthFile process
# touches that file every 10 seconds, and removes it once it is not (path
# and interval in config/config.exs). Connected means a heartbeat sent and
# acknowledged in the last two heartbeat intervals, on a gateway connection
# the previous check saw too, so the check fails once the bot loses the
# gateway or loops on reconnects Discord refuses, and also once the bot
# stops refreshing the file at all (a hung VM). Coolify's
# command health check runs the same one word, since its command field
# refuses quotes, pipes and `$(...)` (see README.md). Owned by root and not
# writable by the bot user, like the release.
COPY --chmod=0755 apps/bot/docker/janus-bot-healthcheck /usr/local/bin/

# The start period covers the VM booting, Nostrum connecting and
# identifying, the first heartbeat, which Nostrum sends after a random delay
# of up to one heartbeat interval (about 41 seconds) after Discord's HELLO,
# the HealthFile check that counts it, up to 20 seconds later since a
# connection counts from the second check that sees it, and the next probe,
# up to 15 seconds later. A healthy first boot turns healthy within about 70
# seconds at worst, usually well under a minute; 90 seconds leave room for a
# slow start and Discord's connection queue. Only a success counts during
# it. After it, three failures in a row, 30 seconds from the first, mark the
# container unhealthy, which outlasts a gateway resume (one or two failed
# probes). No --start-interval: an older builder fails on it, and Coolify's
# command health check replaces these timings with its own anyway. Exec
# form, so no shell runs the check.
HEALTHCHECK --interval=15s --timeout=5s --start-period=90s --retries=3 \
  CMD ["janus-bot-healthcheck"]

# The shell removes a health file left by the run before, such as one
# before Docker restarted the container after a crash: it would otherwise
# pass the check until HealthFile starts, a second or two into the VM's
# boot. It then execs the release's start script, which execs the BEAM, so
# the BEAM is PID 1, receives `docker stop`'s SIGTERM and shuts the bot
# down: Nostrum closes its gateway connection.
CMD ["sh", "-c", "rm -f /tmp/janus-bot-healthy; exec bin/bot start"]
