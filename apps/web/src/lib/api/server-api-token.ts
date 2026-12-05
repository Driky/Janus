// The server's development default for WEB_API_TOKEN.
const developmentToken = "dev-only-web-api-token-not-for-production";

// Both clients' development defaults, which the server refuses in production
// in either variable.
const developmentTokens = new Set([developmentToken, "dev-only-bot-api-token-not-for-production"]);

// At least 32 characters, all visible ASCII (0x21 to 0x7E): the rule the
// server applies to every client's token. Anything else would break the
// Authorization header, or inject another header into the request.
const tokenShape = /^[\x21-\x7E]{32,}$/;

/**
 * The web app's API token for the server, from the value of the
 * `SERVER_API_TOKEN` environment variable. In development it falls back to
 * the server's development default. So does a build: SvelteKit validates
 * variables while building but reads them again when the built app starts,
 * so the build's value is never used. When the built app starts, a missing
 * value is a deployment mistake, so it throws, and so does either client's
 * development default, which the server refuses in production. A value that breaks the
 * shape rule throws too, in development as well.
 */
export function serverApiToken(
  configured: string | undefined,
  { dev, building }: { dev: boolean; building: boolean },
): string {
  const developmentAllowed = dev || building;
  if (configured !== undefined && developmentTokens.has(configured) && !developmentAllowed) {
    throw new Error(
      "SERVER_API_TOKEN must not be the development default of either client (the web app or the bot), which the server refuses in production. Set it to the web app's API token, the server's WEB_API_TOKEN.",
    );
  }
  if (configured) {
    return checkedToken(configured);
  }
  if (developmentAllowed) {
    return developmentToken;
  }
  throw new Error(
    "SERVER_API_TOKEN is not set. Set it to the web app's API token, the server's WEB_API_TOKEN.",
  );
}

// The message never shows the value: it is a secret, even when it is refused.
function checkedToken(configured: string): string {
  if (!tokenShape.test(configured)) {
    throw new Error(
      "SERVER_API_TOKEN must be at least 32 visible ASCII characters, with no spaces, control characters or newlines. Generate one with: openssl rand -hex 32",
    );
  }
  return configured;
}
