// The server's development default for WEB_API_TOKEN.
const developmentToken = "dev-only-web-api-token-not-for-production";

/**
 * The web app's API token for the server, from the value of the
 * `SERVER_API_TOKEN` environment variable. In development it falls back to
 * the server's development default. So does a build: SvelteKit validates
 * variables while building but reads them again when the built app starts,
 * so the build's value is never used. When the built app starts, a missing
 * value is a deployment mistake, so it throws.
 */
export function serverApiToken(
  configured: string | undefined,
  { dev, building }: { dev: boolean; building: boolean },
): string {
  if (configured) {
    return configured;
  }
  if (dev || building) {
    return developmentToken;
  }
  throw new Error(
    "SERVER_API_TOKEN is not set. Set it to the web app's API token, the server's WEB_API_TOKEN.",
  );
}
