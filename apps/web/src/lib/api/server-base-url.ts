// Where `mix phx.server` listens in development.
const localServerUrl = "http://localhost:4000";

/**
 * The server's base URL, from the value of the `SERVER_BASE_URL` environment
 * variable. In development it falls back to the local Phoenix server. So does
 * a build: SvelteKit validates variables while building but reads them again
 * when the built app starts, so the build's value is never used. When the
 * built app starts, a missing value is a deployment mistake, so it throws
 * instead of guessing.
 */
export function serverBaseUrl(
  configured: string | undefined,
  { dev, building }: { dev: boolean; building: boolean },
): string {
  if (configured) {
    return configured;
  }
  if (dev || building) {
    return localServerUrl;
  }
  throw new Error(
    "SERVER_BASE_URL is not set. Set it to the server's base URL, for example http://server:4000.",
  );
}
