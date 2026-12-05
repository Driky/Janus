# The web app's production image: the SvelteKit adapter-node server, started
# with `node build`. The build context is the repository root (Coolify's base
# directory is /), because the app is built inside the pnpm workspace from the
# root lockfile; Dockerfile.dockerignore keeps the context to what this image
# needs. It builds only the web app and the client_ts package it uses. See
# "Deployment" in README.md.
#
# Every download in the builder is verified (pnpm's SHA-512 below, then the
# lockfile's integrity hashes for every package). The RUN steps that download
# over HTTPS take an optional build secret, ca_bundle, mounted over the system
# CA bundle for that step only. Coolify passes none, so the image's own bundle
# is used; it is there for building behind a proxy that re-signs TLS, with
# `--secret id=ca_bundle,src=<full CA bundle>`, and never ends up in a layer.

# Node.js 26.14.0, the version the root package.json pins (devEngines). The
# tag says which release this is; the digest pins the exact multi-platform
# image, so every build uses identical bits until the pin is moved on purpose.
# The image is built on Debian 13 (trixie).
FROM node:26.14.0-slim@sha256:0266f6c9d930c7e62881a56f737231ea23fc02b0e96703da0784a09032f71389 AS pnpm

# CA certificates, so pnpm and npm verify TLS against the system bundle, the
# one the ca_bundle secret replaces. pnpm reads that bundle on its own; Node.js
# trusts only its built-in list unless NODE_USE_SYSTEM_CA is set.
RUN apt-get update \
  && apt-get install -y --no-install-recommends ca-certificates \
  && rm -rf /var/lib/apt/lists/*
ENV NODE_USE_SYSTEM_CA=1 \
  NPM_CONFIG_UPDATE_NOTIFIER=false

# pnpm 12.26.0, the version the root package.json pins (packageManager). The
# Node.js image ships no corepack, and pnpm 12 is a native executable: the
# `pnpm` package on npm is only a wrapper whose install script links the
# binary from the per-platform package @pnpm/exe.linux-<arch>. That binary is
# installed here directly, the way Vite+ installs it for development, checked
# against the SHA-512 the npm registry publishes for that package (its
# dist.integrity, in hex). npm pack only downloads the tarball. TARGETARCH is
# set by BuildKit, which this image needs (as it does for RUN --mount); an
# empty value means another builder, so the step says that instead of
# reporting an unknown architecture.
ARG TARGETARCH
ENV PNPM_VERSION=12.26.0 \
  PNPM_SHA512_X64=31988c493902f1bb87dc419f903a28b5cd96bc4ff9b54cd786b33a855702803592ed66d4ec079f8cb029ee1123070ef813cf095e0969eddf80d0149b46df75c8 \
  PNPM_SHA512_ARM64=52b2865e97139af9bb4bc9c43027099349d1abf1adb8953e6e161a5ed8d0ffd9ca4fd1c420d98c2c46497a58bdc1f81f82bf9c58fd61bf848f860640384457ff
RUN --mount=type=secret,id=ca_bundle,target=/etc/ssl/certs/ca-certificates.crt,required=false \
  case "${TARGETARCH}" in \
    amd64) arch=x64 sha512="${PNPM_SHA512_X64}" ;; \
    arm64) arch=arm64 sha512="${PNPM_SHA512_ARM64}" ;; \
    "") echo "TARGETARCH is not set: build this image with BuildKit, which sets it" >&2; exit 1 ;; \
    *) echo "No pinned pnpm build for ${TARGETARCH}" >&2; exit 1 ;; \
  esac \
  && cd /tmp \
  && npm pack --silent --cache /tmp/npm-cache "@pnpm/exe.linux-${arch}@${PNPM_VERSION}" \
  && echo "${sha512}  pnpm-exe.linux-${arch}-${PNPM_VERSION}.tgz" | sha512sum -c - \
  && tar -xzf "pnpm-exe.linux-${arch}-${PNPM_VERSION}.tgz" package/pnpm \
  && install -m 0755 package/pnpm /usr/local/bin/pnpm \
  && rm -rf /tmp/npm-cache /tmp/package /tmp/*.tgz \
  && pnpm --version

WORKDIR /app

# Every package in the lockfile, downloaded into pnpm's store from the
# lockfile alone, so this layer is reused until pnpm-lock.yaml or
# pnpm-workspace.yaml (which holds the catalog, overrides and policies)
# changes. The installs below copy from the store without the network. pnpm
# fetch also links every package into node_modules/.pnpm, which is removed:
# left there, the production install below would keep the development
# packages next to its own.
COPY pnpm-lock.yaml pnpm-workspace.yaml ./
RUN --mount=type=secret,id=ca_bundle,target=/etc/ssl/certs/ca-certificates.crt,required=false \
  pnpm fetch \
  && rm -rf node_modules

# The manifests of the workspace root, the web app and client_ts, the
# projects the installs below read. The root manifest also pins pnpm, which
# must match the version installed above.
COPY package.json ./
COPY apps/web/package.json apps/web/
COPY packages/client_ts/package.json packages/client_ts/

# Builds the app. The install takes the web app's dependencies, development
# ones included, exactly as the lockfile records them (--frozen-lockfile fails
# the build when it is out of date), from the store only (--offline).
# --ignore-scripts skips the web app's `prepare` script, `svelte-kit sync`,
# which would run before the sources are here; the SvelteKit plugin syncs again
# when the build starts. It also skips the dependencies' install scripts,
# which no install of this workspace runs: pnpm-workspace.yaml allows none.
# client_ts is a workspace link that only provides types, which the build
# erases.
FROM pnpm AS builder
RUN pnpm install --offline --frozen-lockfile --filter web --ignore-scripts
COPY packages/client_ts/src packages/client_ts/src
COPY apps/web apps/web
WORKDIR /app/apps/web
# The runner's web user does not own the app, so every file of it is made
# readable by all and writable by its owner only, whatever modes the build or
# the checkout gave it.
RUN node_modules/.bin/vp build \
  && chmod -R a+rX,go-w build package.json

# The production dependencies alone: openapi-fetch, which adapter-node leaves
# out of the build because it is in `dependencies`, and what it depends on.
# A filtered `pnpm install --prod`, still frozen to the lockfile and offline,
# installs them in pnpm's layout: the packages under node_modules/.pnpm at the
# root, and a link to each in apps/web/node_modules. `pnpm deploy` was set
# aside because it resolves dependencies again, asking the registry for
# metadata instead of trusting the lockfile, and copies the whole web app
# folder, sources included. pnpm also links every workspace project into
# node_modules/.pnpm/node_modules, where nothing resolves them from; both links
# are removed, since the runner has no packages/client_ts for one to point at
# and the image keeps only the two packages it runs with.
FROM pnpm AS production-dependencies
RUN pnpm install --offline --frozen-lockfile --prod --filter web --ignore-scripts \
  && rm node_modules/.pnpm/node_modules/client_ts node_modules/.pnpm/node_modules/web \
  && chmod -R a+rX,go-w node_modules apps/web/node_modules

# The same Node.js image as the builder, without pnpm.
FROM node:26.14.0-slim@sha256:0266f6c9d930c7e62881a56f737231ea23fc02b0e96703da0784a09032f71389 AS runner

# curl, which Coolify's health check runs inside the container. It only calls
# the app over plain HTTP on localhost, so no CA certificates are installed;
# Node.js verifies TLS with its built-in list. npm and npx, which the Node.js
# image ships (it has no corepack), are removed: like the server's runner,
# this one carries no package tooling a compromised process could install
# code with. The app only needs node.
RUN apt-get update \
  && apt-get install -y --no-install-recommends curl \
  && rm -rf /var/lib/apt/lists/* \
  && rm -r /usr/local/lib/node_modules/npm /usr/local/bin/npm /usr/local/bin/npx

RUN useradd --system --user-group --home-dir /app --shell /usr/sbin/nologin web

# The app in /app belongs to root and runs as the web user, which can read it
# but not change it: a compromised web process cannot persist by rewriting its
# own code, which stays as built until the next deploy. The app writes no
# files at runtime. The layout is the workspace's, so the links pnpm made in
# apps/web/node_modules still point into node_modules/.pnpm. package.json
# declares the build's files as ES modules.
WORKDIR /app
COPY --from=production-dependencies /app/node_modules node_modules
COPY --from=production-dependencies /app/apps/web/node_modules apps/web/node_modules
COPY --from=builder /app/apps/web/build apps/web/build
COPY --from=builder /app/apps/web/package.json apps/web/

# `node build` resolves from here, the directory `docker exec` commands run in.
WORKDIR /app/apps/web

USER web

ENV NODE_ENV=production

# Documents the port only; it publishes nothing. adapter-node listens on
# PORT, 3000 by default, on every interface (HOST, 0.0.0.0 by default).
EXPOSE 3000

# Exec form, so node is PID 1 and `docker stop`'s SIGTERM reaches it;
# adapter-node then stops taking connections and exits once the open requests
# finish, or after SHUTDOWN_TIMEOUT seconds (30 by default; `docker stop` kills
# the container after 10 unless told otherwise).
CMD ["node", "build"]
