# src/lib/api

The only place that imports the generated TypeScript client from `packages/client_ts` and calls the server through `openapi-fetch`. Routes and components reach the server through this folder, never directly.

- `client.ts`: `createServerClient(baseUrl, apiToken, fetch)` builds the typed `openapi-fetch` client from the generated `paths`, sending the API token as a bearer token on every request. Pass SvelteKit's `fetch` from a server `load`.
- `server-base-url.ts`: resolves the `SERVER_BASE_URL` environment variable (see `src/env.ts`).
- `server-api-token.ts`: resolves the `SERVER_API_TOKEN` environment variable (see `src/env.ts`).
- `server-status.ts`: `getServerStatus(client)` pings `GET /api/ping` and returns `up` with the answer, or `down` (logged) on an error status, the server refusing the API token, a failed request or a timeout.

See [Code quality](../../../../../docs/design.md#code-quality).
