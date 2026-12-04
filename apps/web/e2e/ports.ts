/**
 * Ports of the smoke test: the built web app, and the stub of the server it
 * pings. Each can be moved with an environment variable, so several checkouts
 * can run the smoke test at once without colliding on a port.
 */
export const webAppPort = portFromEnv("E2E_WEB_PORT", 4300);
export const serverStubPort = portFromEnv("E2E_SERVER_STUB_PORT", 4301);

function portFromEnv(name: string, defaultPort: number): number {
  const configured = process.env[name];
  if (configured === undefined || configured === "") {
    return defaultPort;
  }
  const port = Number(configured);
  if (!Number.isInteger(port) || port < 1 || port > 65_535) {
    throw new Error(`${name} must be a port number from 1 to 65535, but it is "${configured}".`);
  }
  return port;
}
