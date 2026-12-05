# apps/web

The SvelteKit web app in TypeScript, driven by Vite+. It talks to the server only through the generated TypeScript client in `packages/client_ts`.

Run `vp dev`, `vp test`, `vp check`, `vp run svelte-check`, `vp run fallow`, `vp run depcruise`, `vp build` and `vp run e2e` from this folder; the setup steps are in the root [README](../../README.md#web-app-appsweb). Formatter, linter, test and task settings live in `vite.config.ts`, and the production build uses `adapter-node`. `svelte-runes.ts` holds the rule that turns on Svelte's runes mode for the app's own files, with fast-check properties in `svelte-runes.test.ts`.

| Folder                    | Content                                                                          |
| ------------------------- | -------------------------------------------------------------------------------- |
| `src/routes/`             | Pages and their tests; they never import infrastructure                          |
| `src/lib/domain/`         | Domain rules in plain TypeScript, importing nothing outside the folder           |
| `src/lib/api/`            | The only code that calls the server through the generated client                 |
| `src/lib/infrastructure/` | Not created yet: any other adapter to the outside world, such as browser storage |
| `src/env.ts`              | The environment variables the app reads, declared with `defineEnvVars`           |
| `e2e/`                    | Playwright smoke tests and the stub of the server they run against               |

## Talking to the server

The web app calls the server only from server-side `load` functions (`+page.server.ts`), never from the browser: the server's base URL is private configuration of the web app's container, and the server sends no CORS headers. A `load` builds the client with `createServerClient` from `src/lib/api/client.ts`, passing SvelteKit's `fetch`, and calls an operation module from `src/lib/api`.

The home page shows the server status this way: `getServerStatus` pings `GET /api/ping` and returns `up` with the server's answer, or `down` when the server answers with an error status, answers a success without a `PingResponse` body (no body at all, or one that is not `{"message":"pong"}`), the request fails, or no answer comes within 3 seconds. A `down` status is logged with its cause on the web app's server, and the page says the ping failed instead of erroring.

`SERVER_BASE_URL`, declared in `src/env.ts` and imported from `$app/env/private`, is the server's base URL, for example `http://server:4000`. SvelteKit reads and checks it when the app starts. In development (`vp dev`) and during `vp build` it defaults to `http://localhost:4000`; a built app started without it, or with that development default, which the server refuses in production, fails to start with an error naming the variable. A value that is not an absolute `http` or `https` URL, such as `server:4000`, stops the app from starting the same way, in development too.

`SERVER_API_TOKEN`, declared in `src/env.ts` and imported from `$app/env/private` in `+page.server.ts`, is the web app's API token for the server, the server's `WEB_API_TOKEN`. `createServerClient` sends it as `Authorization: Bearer <token>` on every request. It stays on the web app's server and never reaches the browser; the smoke test checks that nothing the browser receives holds it. In development and during `vp build` it defaults to `dev-only-web-api-token-not-for-production`, the development server's default for `WEB_API_TOKEN`; a built app started without it, or with that development default, which the server refuses in production, fails to start with an error naming the variable. A value shorter than 32 characters or with a character outside visible ASCII (no spaces, control characters or newlines) stops the app the same way, in development too, and the error never shows the value. Generate one with `openssl rand -hex 32`. When the server refuses the token, the page shows the server as `down` and the web app's server logs `The server rejected the web app's API token (401); check SERVER_API_TOKEN. Showing it as down.`

## Smoke test

`vp run e2e` runs the Playwright tests in `e2e/` with the settings in `playwright.config.ts`, in Chromium only. Playwright builds the app with `vp build` and starts it with `node build` on http://127.0.0.1:4300 (`E2E_WEB_PORT` moves it), the way the production container runs it, so a broken build, an app that fails to start or a page that fails to render all fail the test. The app's `SERVER_BASE_URL` points at `e2e/server-stub.ts`, which Playwright starts on port 4301 (`E2E_SERVER_STUB_PORT` moves it) as global setup and which answers `GET /api/ping` with the `PingResponse` of the generated client, so the test checks that the home page shows the server as up without Phoenix or Postgres. A second test fails on any uncaught error or console error in the browser. `forbidOnly` is on everywhere, so a `test.only` left in a spec fails the run instead of silently skipping the other tests. `e2e/ports.ts` reads both ports, so two checkouts can run the smoke test at the same time on different ports.

`vp test` leaves `e2e/` out (`test.exclude` in `vite.config.ts`), so the Playwright specs never run in Vitest. The lefthook `web-e2e` pre-push command and the CI `web` job both run `vp run web#e2e` from the repository root.

## Code quality checks

- `vp check` runs Oxfmt, Oxlint and the TypeScript type check on the files of this folder. Oxfmt formats `.svelte` files too (`fmt.svelte`), and Oxlint reports its default rules as errors (`lint.categories`), so a misformatted file, a lint finding or a type error in a `.ts` file fails it. It does not see types inside `.svelte` files.
- `vp run svelte-check` runs [svelte-check](https://github.com/sveltejs/language-tools/tree/master/packages/svelte-check) with `--tsgo`, which type-checks `.svelte` files and the `.ts` files they import on TypeScript 7.0.2, installed as `@typescript/native` because `typescript` stays on 6 for SvelteKit. `--fail-on-warnings` makes Svelte compiler warnings, such as accessibility ones, fail it too.
- Oxlint does not report unused variables inside `.svelte` scripts, so `tsconfig.json` turns on `noUnusedLocals` and `noUnusedParameters`: svelte-check then fails on an unused variable or parameter in a `.svelte` file, and both checks fail on one in a `.ts` file. A variable used only in the markup counts as used.
- `vp run fallow` runs [fallow](https://docs.fallow.tools) for unused files, exports, types and dependencies, and for duplicated code. It fails on every finding. `.fallowrc.json` holds the duplication settings.
- `vp run depcruise` runs [dependency-cruiser](https://github.com/sverweij/dependency-cruiser) with the import rules in `.dependency-cruiser.js`. Infrastructure there means the generated client, `openapi-fetch`, `src/lib/infrastructure` and Node.js built-in modules.
- The Svelte compiler removes type-only imports from `.svelte` files before dependency-cruiser reads them, so the `lint.overrides` in `vite.config.ts` repeat the client and infrastructure rules for `.svelte` files, and `vp check` reports them.

See [Stack](../../docs/design.md#stack), [Code quality](../../docs/design.md#code-quality) and [Web app](../../docs/design.md#web-app).
