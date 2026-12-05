// Where `mix phx.server` listens in development.
const localServerUrl = "http://localhost:4000";

const serverUrlProtocols = new Set(["http:", "https:"]);

/**
 * The server's base URL, from the value of the `SERVER_BASE_URL` environment
 * variable. In development it falls back to the local Phoenix server. So does
 * a build: SvelteKit validates variables while building but reads them again
 * when the built app starts, so the build's value is never used. When the
 * built app starts, a missing value is a deployment mistake, so it throws
 * instead of guessing. A value that is not an absolute http or https URL
 * throws too, so the app fails at start instead of showing the server as
 * down on every visit.
 */
export function serverBaseUrl(
  configured: string | undefined,
  { dev, building }: { dev: boolean; building: boolean },
): string {
  if (configured) {
    return checkedServerUrl(configured);
  }
  if (dev || building) {
    return localServerUrl;
  }
  throw new Error(
    "SERVER_BASE_URL is not set. Set it to the server's base URL, for example http://janus-server:4000.",
  );
}

function checkedServerUrl(configured: string): string {
  const protocol = URL.parse(configured)?.protocol;
  if (protocol === undefined || !serverUrlProtocols.has(protocol)) {
    throw new Error(
      `SERVER_BASE_URL must be an http or https URL, for example http://janus-server:4000, but it is "${configured}".`,
    );
  }
  return configured;
}
