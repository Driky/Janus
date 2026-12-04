type Environment = Record<string, string | undefined>;

// Where `mix phx.server` listens in development.
const localServerUrl = "http://localhost:4000";

/**
 * The server's base URL, from the `SERVER_BASE_URL` environment variable.
 * In development it falls back to the local Phoenix server; anywhere else a
 * missing value is a deployment mistake, so it throws instead of guessing.
 */
export function serverBaseUrl(env: Environment, { dev }: { dev: boolean }): string {
  const configured = env.SERVER_BASE_URL;
  if (configured) {
    return configured;
  }
  if (dev) {
    return localServerUrl;
  }
  throw new Error(
    "SERVER_BASE_URL is not set. Set it to the server's base URL, for example http://server:4000.",
  );
}
