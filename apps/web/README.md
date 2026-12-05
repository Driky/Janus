# apps/web

The SvelteKit web app in TypeScript, driven by Vite+. It talks to the server only through the generated TypeScript client in `packages/client_ts`.

Run `vp dev`, `vp test`, `vp check`, `vp run svelte-check`, `vp run fallow`, `vp run depcruise`, `vp build` and `vp run e2e` from this folder; the setup steps are in the root [README](../../README.md#web-app-appsweb). Formatter, linter, test and task settings live in `vite.config.ts`, and the production build uses `adapter-node`; `Dockerfile` builds the production image (see [Deployment](#deployment)). `svelte-runes.ts` holds the rule that turns on Svelte's runes mode for the app's own files, with fast-check properties in `svelte-runes.test.ts`.

| Folder                    | Content                                                                          |
| ------------------------- | -------------------------------------------------------------------------------- |
| `src/routes/`             | Pages, the `/health` endpoint and their tests; they never import infrastructure  |
| `src/lib/domain/`         | Domain rules in plain TypeScript, importing nothing outside the folder           |
| `src/lib/api/`            | The only code that calls the server through the generated client                 |
| `src/lib/infrastructure/` | Not created yet: any other adapter to the outside world, such as browser storage |
| `src/env.ts`              | The environment variables the app reads, declared with `defineEnvVars`           |
| `e2e/`                    | Playwright smoke tests and the stub of the server they run against               |

## Talking to the server

The web app calls the server only from server-side `load` functions (`+page.server.ts`), never from the browser: the server's base URL is private configuration of the web app's container, and the server sends no CORS headers. A `load` builds the client with `createServerClient` from `src/lib/api/client.ts`, passing SvelteKit's `fetch`, and calls an operation module from `src/lib/api`.

The home page shows the server status this way: `getServerStatus` pings `GET /api/ping` and returns `up` with the server's answer, or `down` when the server answers with an error status, answers a success without a `PingResponse` body (no body at all, or one that is not `{"message":"pong"}`), the request fails, or no answer comes within 3 seconds. A `down` status is logged with its cause on the web app's server, and the page says the ping failed instead of erroring.

`SERVER_BASE_URL`, declared in `src/env.ts` and imported from `$app/env/private`, is the server's base URL, for example `http://janus-server:4000`, the address it has in Coolify. SvelteKit reads and checks it when the app starts. In development (`vp dev`) and during `vp build` it defaults to `http://localhost:4000`; a built app started without it fails to start with an error naming the variable. A value that is not an absolute `http` or `https` URL, such as `server:4000`, stops the app from starting the same way, in development too.

`SERVER_API_TOKEN`, declared in `src/env.ts` and imported from `$app/env/private` in `+page.server.ts`, is the web app's API token for the server, the server's `WEB_API_TOKEN`. `createServerClient` sends it as `Authorization: Bearer <token>` on every request. It stays on the web app's server and never reaches the browser; the smoke test checks that nothing the browser receives holds it. In development and during `vp build` it defaults to `dev-only-web-api-token-not-for-production`, the development server's default for `WEB_API_TOKEN`; a built app started without it, or with either client's development default (this one or the bot's, `dev-only-bot-api-token-not-for-production`), which the server refuses in production, fails to start with an error naming the variable. A value shorter than 32 characters or with a character outside visible ASCII (no spaces, control characters or newlines) stops the app the same way, in development too, and the error never shows the value. Generate one with `openssl rand -hex 32`. When the server refuses the token, the page shows the server as `down` and the web app's server logs `The server rejected the web app's API token (401); check SERVER_API_TOKEN. Showing it as down.`

## Smoke test

`vp run e2e` runs the Playwright tests in `e2e/` with the settings in `playwright.config.ts`, in Chromium only. Playwright builds the app with `vp build`, starts it with `node build` on http://127.0.0.1:4300 (`E2E_WEB_PORT` moves it), the way the production container runs it, and waits until `/health` answers, so a broken build, an app that fails to start or a page that fails to render all fail the test. The app's `SERVER_BASE_URL` points at `e2e/server-stub.ts`, which Playwright starts on port 4301 (`E2E_SERVER_STUB_PORT` moves it) as global setup and which answers `GET /api/ping` with the `PingResponse` of the generated client only when the request carries the web app's test API token, which `e2e/api-token.ts` shares with `playwright.config.ts`, and with `401` and the typed `ErrorResponse` body otherwise. So the test that the home page shows the server as up, without Phoenix or Postgres, also proves that the web app sends its token. A second test fails on any uncaught error or console error in the browser, a third checks that the built app answers `/health` the way Coolify's health check expects (see [Health check](#health-check)), and a fourth collects every response the browser receives while loading the home page (HTML, JavaScript, CSS and JSON) and fails when one holds the token. `forbidOnly` is on everywhere, so a `test.only` left in a spec fails the run instead of silently skipping the other tests. `e2e/ports.ts` reads both ports, so two checkouts can run the smoke test at the same time on different ports.

`vp test` leaves `e2e/` out (`test.exclude` in `vite.config.ts`), so the Playwright specs never run in Vitest. The lefthook `web-e2e` pre-push command and the CI `web` job both run `vp run web#e2e` from the repository root.

## Code quality checks

- `vp check` runs Oxfmt, Oxlint and the TypeScript type check on the files of this folder. Oxfmt formats `.svelte` files too (`fmt.svelte`), and Oxlint reports its default rules as errors (`lint.categories`), so a misformatted file, a lint finding or a type error in a `.ts` file fails it. It does not see types inside `.svelte` files.
- `vp run svelte-check` runs [svelte-check](https://github.com/sveltejs/language-tools/tree/master/packages/svelte-check) with `--tsgo`, which type-checks `.svelte` files and the `.ts` files they import on TypeScript 7.0.2, installed as `@typescript/native` because `typescript` stays on 6 for SvelteKit. `--fail-on-warnings` makes Svelte compiler warnings, such as accessibility ones, fail it too.
- Oxlint does not report unused variables inside `.svelte` scripts, so `tsconfig.json` turns on `noUnusedLocals` and `noUnusedParameters`: svelte-check then fails on an unused variable or parameter in a `.svelte` file, and both checks fail on one in a `.ts` file. A variable used only in the markup counts as used.
- `vp run fallow` runs [fallow](https://docs.fallow.tools) for unused files, exports, types and dependencies, and for duplicated code. It fails on every finding. `.fallowrc.json` holds the duplication settings.
- `vp run depcruise` runs [dependency-cruiser](https://github.com/sverweij/dependency-cruiser) with the import rules in `.dependency-cruiser.js`. Infrastructure there means the generated client, `openapi-fetch`, `src/lib/infrastructure` and Node.js built-in modules.
- The Svelte compiler removes type-only imports from `.svelte` files before dependency-cruiser reads them, so the `lint.overrides` in `vite.config.ts` repeat the client and infrastructure rules for `.svelte` files, and `vp check` reports them.

## Deployment

Coolify builds the web app's image from [`Dockerfile`](Dockerfile), with the repository root as the build context: the app is installed and built inside the pnpm workspace, from the root `package.json`, `pnpm-workspace.yaml` and `pnpm-lock.yaml`. [`Dockerfile.dockerignore`](Dockerfile.dockerignore) keeps the context to those three files, the web app's build inputs (`package.json`, `vite.config.ts`, `svelte-runes.ts`, `tsconfig.json`, `src/` without its tests, and `static/` once it exists) and `packages/client_ts` (`package.json` and `src/`): about 120 kB, where the whole checkout with its installed dependencies is over 350 MB. BuildKit reads that file because it sits next to the Dockerfile under the Dockerfile's name, so it applies to this image only and leaves any other image built from the root alone.

The build needs BuildKit, Docker's default builder and the one Coolify uses, as the server's image does for `RUN --mount`: the context file, the `RUN --mount` build secret and `TARGETARCH`, which picks the pnpm build, all come from it. The legacy builder stops at the first `RUN --mount` with Docker's own error saying the option requires BuildKit. The CI `web` job builds the image the same way on every push, so a build input missing from the allowlist fails there before it fails in Coolify (see [Continuous integration](../../README.md#continuous-integration)).

- **pnpm stage:** `node:26.14.0-slim`, pinned by tag and digest: Node.js 26.14.0, the version the root `package.json` pins, on Debian 13. pnpm 12 is a native executable, published for each platform as `@pnpm/exe.linux-<arch>`; the stage downloads the one for the build's architecture (amd64 or arm64) and checks it against the SHA-512 pinned in the Dockerfile, the integrity the npm registry publishes for it. `pnpm fetch` then downloads every package in the lockfile into pnpm's store from `pnpm-lock.yaml` and `pnpm-workspace.yaml` alone, so a change to the sources or the manifests reuses that layer.
- **Builder:** installs the web app's dependencies from the store with `pnpm install --offline --frozen-lockfile --filter web --ignore-scripts`, which fails when the lockfile is out of date, then builds with `vp build`. `--ignore-scripts` skips the `prepare` script (`svelte-kit sync`), which the SvelteKit plugin runs again when the build starts.
- **Production dependencies:** the same install with `--prod`, which leaves only `openapi-fetch` and the one package it depends on, `openapi-typescript-helpers`. adapter-node bundles everything else into `build/` but leaves the packages in `dependencies` out, so the image installs them next to it. The links pnpm makes to the workspace projects in `node_modules/.pnpm/node_modules` are removed, found by their target, which leads out of `node_modules`, so a project added later is removed too: nothing resolves them, and the one to `packages/client_ts` would point at nothing in the runner. `pnpm deploy` was set aside: it resolves the dependencies again against the registry instead of trusting the lockfile.
- **Runner:** the same Node.js image, without pnpm, and with the image's npm and npx removed, so like the server's runner it carries no package tooling. It adds `curl` for Coolify's health check and runs `node build` as the unprivileged `web` user from `/app/apps/web`, with `NODE_ENV=production`. The app (`build/`, `package.json` and the production `node_modules`, in the workspace's layout) belongs to root, so the `web` user can read it but not change it: a compromised web process cannot persist by rewriting its own code, which stays as built until the next deploy. `node` is PID 1, so `docker stop`'s SIGTERM reaches it, and adapter-node lets the open requests finish before it exits, for up to `SHUTDOWN_TIMEOUT` seconds. It declares port 3000 with `EXPOSE`, which publishes nothing. It has no `HEALTHCHECK`: Coolify runs its own.
- **Behind a TLS-intercepting proxy:** the download steps take an optional build secret, `ca_bundle`, mounted over the system CA bundle for that step only. pnpm reads that bundle itself, and the pnpm stage sets `NODE_USE_SYSTEM_CA=1` so that npm, which downloads pnpm, reads it too. Coolify passes none. Pass a full CA bundle with `--secret id=ca_bundle,src=<path>` when your network re-signs TLS.

The app reads its configuration when it starts, so none of it is baked into the image:

| Variable           | Required      | Use                                                                                                                                                                                                                                              |
| ------------------ | ------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `SERVER_BASE_URL`  | Yes           | The server's base URL, an absolute `http` or `https` URL; the app refuses to start without one. In Coolify, `http://janus-server:4000`, the server's network alias (see [Coolify settings](#coolify-settings))                                   |
| `SERVER_API_TOKEN` | Yes           | The web app's API token for the server, the server's `WEB_API_TOKEN`; at least 32 visible ASCII characters, never either client's development default (see [Talking to the server](#talking-to-the-server)). In Coolify, a runtime-only variable |
| `ORIGIN`           | In production | The public origin, `https://janus.driky.lol` (see below)                                                                                                                                                                                         |
| `PORT`             | No            | The HTTP port, 3000 by default                                                                                                                                                                                                                   |
| `HOST`             | No            | The address to listen on, `0.0.0.0` (every IPv4 interface) by default                                                                                                                                                                            |
| `SHUTDOWN_TIMEOUT` | No            | Seconds a stopping app waits for open requests, 30 by default; `docker stop` kills the container after 10 unless given `--time`                                                                                                                  |

Without `ORIGIN`, adapter-node builds the app's origin from each request: the scheme defaults to `https`, and the host comes from the `Host` header. Behind Traefik that already gives `https://janus.driky.lol`, since Traefik keeps the browser's `Host`. `ORIGIN` fixes the origin instead, so it no longer depends on a header the caller controls: SvelteKit's CSRF check, which rejects a form `POST` whose `Origin` header is not the app's origin, then rejects a request that forges both `Host` and `Origin`, such as one from another container on the Docker network. For a local run over plain HTTP, set `ORIGIN` to the local origin, for example `http://localhost:3000`: the default `https` would make the CSRF check reject the browser's own form posts.

### Health check

`GET /health` answers `200` with the plain-text body `ok` and `Cache-Control: no-store`. It answers from the web app alone and never calls the server. The home page would be the wrong check: it pings the server, so a server outage would mark the web container unhealthy and block web deploys. `/_app/version.json` would only show that the static file handler answers, at a path that depends on SvelteKit's `appDir` setting. The smoke test checks `/health` against the production build.

### Run the image locally

From the repository root, with Postgres up (`docker compose up -d db`):

1. Build the server's image and the web app's image. The web app's build context is the repository root:

   ```bash
   docker build -t janus-server apps/server
   ```

   ```bash
   docker build -f apps/web/Dockerfile -t janus-web .
   ```

2. Start the server on the compose network, as in the server's [Run the image locally](../server/README.md#run-the-image-locally), but without mapping its port: only the web app calls it. Wait until `docker logs janus-server` shows `Running ServerWeb.Endpoint`, after the migrations:

   ```bash
   docker compose exec db createdb -U postgres janus_release
   export SECRET_KEY_BASE="$(openssl rand -base64 48)"
   export DATABASE_URL=ecto://postgres:postgres@db/janus_release PHX_HOST=localhost
   export BOT_API_TOKEN="$(openssl rand -hex 32)" WEB_API_TOKEN="$(openssl rand -hex 32)"
   docker run -d --name janus-server --network janus_default -e DATABASE_URL -e SECRET_KEY_BASE -e PHX_HOST -e BOT_API_TOKEN -e WEB_API_TOKEN janus-server
   ```

3. Start the web app on the same network. It reaches the server by its container name, `janus-server`, the name the server answers to in Coolify through its network alias, and sends the server's `WEB_API_TOKEN` as its `SERVER_API_TOKEN`. The port is mapped to loopback here only so you can call it; production maps none. `ORIGIN` is the local origin, since this run serves plain HTTP:

   ```bash
   docker run -d --name janus-web --network janus_default -p 127.0.0.1:3000:3000 -e SERVER_BASE_URL=http://janus-server:4000 -e SERVER_API_TOKEN="$WEB_API_TOKEN" -e ORIGIN=http://localhost:3000 janus-web
   ```

4. Check the home page, which should print `Up: the server answered <q>pong</q> to a ping.`, and the health check, run inside the container the way Coolify runs it, which should print `ok`:

   ```bash
   curl -s http://localhost:3000/ | grep -o 'Up:[^<]*<q>pong</q>[^<]*'
   ```

   ```bash
   docker exec janus-web curl -fsS http://localhost:3000/health
   ```

   After `docker stop janus-server`, the home page shows `Down: the ping to the server failed.` and `/health` still answers `ok`.

5. Clean up:

   ```bash
   docker rm -f janus-web janus-server
   docker compose exec db dropdb -U postgres janus_release
   ```

### Coolify settings

| Setting               | Value                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                               |
| --------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Build pack            | Dockerfile                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          |
| Base directory        | `/`                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                 |
| Dockerfile location   | `/apps/web/Dockerfile`                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              |
| Ports exposes         | `3000`                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              |
| Port mappings         | None: Traefik reaches the container over the Docker network                                                                                                                                                                                                                                                                                                                                                                                                                                                         |
| Health check          | Path `/health`, port 3000, over HTTP                                                                                                                                                                                                                                                                                                                                                                                                                                                                                |
| Domain                | `https://janus.driky.lol`                                                                                                                                                                                                                                                                                                                                                                                                                                                                                           |
| Force HTTPS           | On: Traefik then redirects plain HTTP to HTTPS, which the web app never does on its own, and the redirect check in [After a deploy](#after-a-deploy) relies on it                                                                                                                                                                                                                                                                                                                                                   |
| Destination           | The server's: both resources must be on the same Docker network                                                                                                                                                                                                                                                                                                                                                                                                                                                     |
| Environment variables | `SERVER_BASE_URL=http://janus-server:4000`, `ORIGIN=https://janus.driky.lol`, and `SERVER_API_TOKEN` (the server's `WEB_API_TOKEN`) with "Available at Buildtime" off, so the token never reaches the image build: the build needs none                                                                                                                                                                                                                                                                             |
| Watch paths           | `apps/web/**`, `packages/client_ts/**`, `package.json`, `pnpm-lock.yaml` and `pnpm-workspace.yaml`, one per line, as `node tools/deploy/src/main.ts watch-paths janus-web` prints them. Documentation only, since auto deploy is off: the release reads the same paths from `tools/deploy/src/services.ts` and warns when this setting differs                                                                                                                                                                      |
| Auto deploy           | Off: Coolify's own auto deploy builds every push to the branch, before CI has passed (see [Deployment](../../docs/design.md#deployment)). Releases come from CI's `release` job once every check passed on main ([tools/deploy](../../tools/deploy/README.md)). To deploy by hand, run `node tools/deploy/src/main.ts deploy-service janus-web`, which always forces the deploy: Coolify tags every image `:HEAD`, since it cannot read SHA-256 commit IDs, so a deploy without force runs the previous image again |

`SERVER_BASE_URL` points at the server on the Docker network that Coolify's resources share, not at its public URL, `https://janus-api.driky.lol`. The ping then stays on that network: it does not leave the host to go through Cloudflare and back through Traefik, and it does not depend on Cloudflare being up. The server treats a request without `X-Forwarded-Proto` as internal and answers it over plain HTTP instead of redirecting it to HTTPS (see the server's [Deployment](../server/README.md#deployment)), so `http://` is right here.

`janus-server` is a network alias set on the server's resource (Network aliases in its [Coolify settings](../server/README.md#coolify-settings)), not the server's container name. Coolify 4.7.10 names an application's container `<resource uuid>-<timestamp>`, a new name on every deploy, and that name is its only other address on the network, so a name copied from `docker ps` stops resolving at the server's next deploy. Consistent container name would keep the name fixed, but it turns off rolling updates: Coolify then stops the old container before starting the new one. The alias keeps rolling updates; during one, the old and the new container both answer to it for a moment. The alias resolves only on the destination network, so both resources must be on the same one.

A wrong `SERVER_BASE_URL`, a missing alias or a different network shows only on the home page, as `Down`: the health check never calls the server, so Coolify still marks the container healthy.

### After a deploy

`https://janus.driky.lol` should show the server as up. The page goes through Cloudflare's edge, then Traefik, then the web app, which pings the server over the Docker network:

```bash
curl -fsS https://janus.driky.lol/ | grep 'Up: the server answered'
```

Then the same against the origin, bypassing Cloudflare. `<origin ip>` is the public IP of the Coolify server (Servers in the Coolify dashboard), which stays out of this repository; `--resolve` sends the request there while keeping the hostname for TLS and routing:

```bash
curl -fsS --resolve janus.driky.lol:443:<origin ip> https://janus.driky.lol/ | grep 'Up: the server answered'
```

Plain HTTP must be redirected to HTTPS, both through Cloudflare and at the origin. Each answers a redirect to `https://janus.driky.lol/`, never a `200`:

```bash
curl -i http://janus.driky.lol/
curl -i --resolve janus.driky.lol:80:<origin ip> http://janus.driky.lol/
```

On the Coolify server, the health check must answer `ok` inside the container, the way Coolify runs it, and the container must publish no port, so the second command prints nothing:

```bash
docker exec <web container> curl -fsS http://localhost:3000/health
docker port <web container>
```

When the home page shows `Down: the ping to the server failed.` while `/health` answers `ok`, the web app runs but cannot reach the server. The web app's log names the cause. When the log says the server rejected the web app's API token (401), `SERVER_API_TOKEN` differs from the server's `WEB_API_TOKEN`: set both to the same value and redeploy. Otherwise check, in this order, that `SERVER_BASE_URL` is `http://janus-server:4000`, that the server's resource has the network alias `janus-server`, that the server is up and healthy, and that both resources are on the same destination network.

See [Stack](../../docs/design.md#stack), [Code quality](../../docs/design.md#code-quality) and [Web app](../../docs/design.md#web-app).
