import { building, dev } from "$app/env";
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
});
