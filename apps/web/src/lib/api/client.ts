import type { paths } from "client_ts";
import createClient, { type Client } from "openapi-fetch";

export type ServerClient = Client<paths>;

/**
 * Builds the typed client for the server's HTTP API. Pass SvelteKit's `fetch`
 * from a server `load` so requests go through SvelteKit.
 */
export function createServerClient(
  baseUrl: string,
  fetch: (request: Request) => Promise<Response>,
): ServerClient {
  return createClient<paths>({ baseUrl, fetch });
}
