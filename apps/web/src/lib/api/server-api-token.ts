/**
 * The web app's API token for the server, from the value of the
 * `SERVER_API_TOKEN` environment variable.
 */
export function serverApiToken(
  configured: string | undefined,
  _env: { dev: boolean; building: boolean },
): string {
  return configured ?? "";
}
