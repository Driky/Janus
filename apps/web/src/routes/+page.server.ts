import { SERVER_API_TOKEN, SERVER_BASE_URL } from "$app/env/private";
import { createServerClient } from "#lib/api/client.ts";
import { getServerStatus } from "#lib/api/server-status.ts";

import type { PageServerLoad } from "./$types";

// Runs on the web app's server only: the server's base URL and the web app's
// API token are private configuration, and the server sends no CORS headers,
// so the browser never calls it directly.
export const load: PageServerLoad = async ({ fetch }) => {
  const client = createServerClient(SERVER_BASE_URL, SERVER_API_TOKEN, fetch);
  return { serverStatus: await getServerStatus(client) };
};
