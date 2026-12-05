import { defineConfig, devices } from "@playwright/test";

import { serverApiToken } from "./e2e/api-token.ts";
import { webAppPort } from "./e2e/ports.ts";
import { serverStubUrl } from "./e2e/server-stub.ts";

const webAppUrl = `http://127.0.0.1:${webAppPort}`;

// Smoke tests of the production build: `vp build`, then the adapter-node
// server started with `node build`, the way the web app's container runs it.
// The server it pings is the stub in e2e/server-stub.ts. Both ports are set
// in e2e/ports.ts and can be moved with environment variables.
export default defineConfig({
  testDir: "e2e",
  // A stray `test.only` would skip every other test, in CI and in the
  // pre-push gate alike.
  forbidOnly: true,
  globalSetup: "./e2e/server-stub.ts",
  use: {
    baseURL: webAppUrl,
    trace: "retain-on-failure",
  },
  projects: [{ name: "chromium", use: { ...devices["Desktop Chrome"] } }],
  webServer: {
    command: "vp build && node build",
    // Playwright polls this until the app answers, and starts the stub only
    // afterwards (global setup runs after the web server is up). The home
    // page would ping the stub before it listens, so poll the health check,
    // which never asks the server, as Coolify does.
    url: `${webAppUrl}/health`,
    env: {
      HOST: "127.0.0.1",
      PORT: String(webAppPort),
      SERVER_BASE_URL: serverStubUrl,
      SERVER_API_TOKEN: serverApiToken,
    },
    reuseExistingServer: false,
  },
});
