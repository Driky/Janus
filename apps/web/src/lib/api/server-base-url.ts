type Environment = Record<string, string | undefined>;

/** The server's base URL, from the `SERVER_BASE_URL` environment variable. */
export function serverBaseUrl(env: Environment, _options: { dev: boolean }): string {
  return env.SERVER_BASE_URL!;
}
