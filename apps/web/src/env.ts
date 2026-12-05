import { building, dev } from "$app/env";
import { serverApiToken } from "#lib/api/server-api-token.ts";
import { serverBaseUrl } from "#lib/api/server-base-url.ts";
import { defineEnvVars } from "@sveltejs/kit/env";

// Environment variables of the web app, read when it starts. Import them from
// `$app/env/private` in server-only code.
export const variables = defineEnvVars({
  SERVER_BASE_URL: {
    description:
      "Base URL of the server's HTTP API, such as http://janus-server:4000. Optional in development, where it defaults to http://localhost:4000.",
    schema: (value: string | undefined) => serverBaseUrl(value, { dev, building }),
  },
  SERVER_API_TOKEN: {
    description:
      "The web app's API token for the server, the server's WEB_API_TOKEN: at least 32 visible ASCII characters. Optional in development, where it defaults to dev-only-web-api-token-not-for-production.",
    schema: (value: string | undefined) => serverApiToken(value, { dev, building }),
  },
});
