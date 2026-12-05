# The server's production image: a `mix release` named server, built from
# this folder alone, which is the build context (Coolify's base directory is
# /apps/server). See "Deployment" in README.md.
#
# Every download in the builder is verified (the Elixir checksum below,
# Hex's signed installs, rebar3's SHA-512, mix.lock's hashes). The RUN steps
# that download over HTTPS take an optional build secret, ca_bundle, mounted
# over the system CA bundle for that step only. Coolify passes none, so the
# image's own bundle is used; it is there for building behind a proxy that
# re-signs TLS, with `--secret id=ca_bundle,src=<full CA bundle>`, and never
# ends up in a layer.

# Erlang/OTP 29.0.6, the version mise.toml pins. The tag says which release
# this is; the digest pins the exact multi-platform image, so every build uses
# identical bits until the pin is moved on purpose. The image is built on
# Debian 13 (trixie), which the runner stage must match.
FROM erlang:29.0.6-slim@sha256:ba58d509e4b6af3fa490ee13112cdedd80c6dd3b6d4bee5fd60ae9dcc07766a5 AS builder

RUN apt-get update \
  && apt-get install -y --no-install-recommends ca-certificates curl unzip \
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

WORKDIR /app
ENV MIX_ENV=prod

# Dependencies first, so a change under lib/ reuses these layers.
# --check-locked fails the build when mix.lock does not match mix.exs. Hex
# trusts its own bundled CA list unless HEX_CACERTS_PATH names one, so it is
# pointed at the system bundle, the one the ca_bundle secret replaces.
COPY mix.exs mix.lock ./
RUN --mount=type=secret,id=ca_bundle,target=/etc/ssl/certs/ca-certificates.crt,required=false \
  HEX_CACERTS_PATH=/etc/ssl/certs/ca-certificates.crt mix deps.get --only prod --check-locked

# The compile-time config, before the dependencies compile against it.
COPY config/config.exs config/prod.exs config/
RUN mix deps.compile

COPY priv priv
COPY lib lib
RUN mix compile

# runtime.exs is read when the release starts, not at compile time, so a
# change to it only rebuilds the release. The runner's server user does not
# own the release, so every file in it is made readable by all and writable
# by its owner only, whatever modes the checkout gave the copied files.
COPY config/runtime.exs config/
RUN mix release \
  && chmod -R a+rX,go-w _build/prod/rel/server

# Debian 13 (trixie) slim, the release the builder's Erlang is built on, so
# the ERTS copied into the release finds the same libraries. The dated tag
# names the snapshot; the digest pins it.
FROM debian:trixie-20261123-slim@sha256:8aa5a7bf5a1955bddbe7d74fcdd0b91ab30e74362a8b73af672b0481b35b44a0 AS runner

# The runtime libraries the erlang image installs: what ERTS and its crypto
# library link against (libtinfo, libstdc++, libcrypto from libssl3t64) and
# libsctp1, which ERTS loads when it starts and warns about when missing.
# Plus CA certificates for outbound TLS, and curl, which Coolify's health
# check runs inside the container.
RUN apt-get update \
  && apt-get install -y --no-install-recommends \
    ca-certificates curl libsctp1 libssl3t64 libstdc++6 libtinfo6 \
  && rm -rf /var/lib/apt/lists/*

ENV LANG=C.UTF-8

RUN useradd --system --user-group --home-dir /app --shell /usr/sbin/nologin server

# The release in /app belongs to root and the server runs as the server
# user, which can read it but not change it: a compromised server process
# cannot persist by rewriting its own code or config, which stays as built
# until the next deploy. What the release writes at runtime goes to /tmp
# instead: RELEASE_TMP, where the start script would write a runtime config
# it reboots with, and the crash dump, which Erlang writes to the working
# directory otherwise.
# bin/server resolves from here, the directory `docker exec` commands run in.
WORKDIR /app
COPY --from=builder /app/_build/prod/rel/server ./
ENV RELEASE_TMP=/tmp \
  ERL_CRASH_DUMP=/tmp/erl_crash.dump

USER server

ENV PHX_SERVER=true

# No Erlang distribution. The release turns it on by default, which starts
# epmd on port 4369 and a distribution listener on a random port, both on
# every interface of the Docker network, guarded only by the cookie baked
# into the image: anyone holding the image could connect and run code.
# Nothing here needs it; `bin/server eval` does not use it, and `bin/server
# remote` stops working.
ENV RELEASE_DISTRIBUTION=none

# Documents the port only; it publishes nothing.
EXPOSE 4000

# Migrates, then starts the server, in the new container. Coolify's
# pre-deployment command would run in the container already serving (the old
# image, or none on the first deploy), so it is left empty; see "Deployment"
# in README.md. A failed migration exits non-zero, so the new container never
# turns healthy and Coolify keeps the old one serving. exec hands the shell's
# PID to the release, so once the server starts, `docker stop`'s SIGTERM
# reaches the BEAM. While the migrations run, PID 1 is the shell, which
# ignores SIGTERM; see "Migrations" in README.md.
CMD ["sh", "-c", "bin/server eval 'Server.Release.migrate()' && exec bin/server start"]
