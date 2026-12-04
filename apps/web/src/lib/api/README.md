# src/lib/api

The only place that imports the generated TypeScript client from `packages/client_ts` and calls the server through `openapi-fetch`. Routes and components reach the server through this folder, never directly.

- `client.ts`: `createServerClient(baseUrl, fetch)` builds the typed `openapi-fetch` client from the generated `paths`. Pass SvelteKit's `fetch` from a server `load`.
- `server-base-url.ts`: resolves the `SERVER_BASE_URL` environment variable (see `src/env.ts`).
- `server-status.ts`: `getServerStatus(client)` pings `GET /api/ping` and returns `up` with the answer, or `down` (logged) on an error status, a failed request or a timeout.

See [Code quality](../../../../../docs/design.md#code-quality).
