import { defineConfig, devices } from "@playwright/test";

import { serverStubUrl } from "./e2e/server-stub.ts";

const webAppUrl = "http://127.0.0.1:4300";

// Smoke tests of the production build: `vp build`, then the adapter-node
// server started with `node build`, the way the web app's container runs it.
// The server it pings is the stub in e2e/server-stub.ts.
export default defineConfig({
  testDir: "e2e",
  forbidOnly: Boolean(process.env.CI),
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
    // page would ping the stub before it listens, so poll a static file.
    url: `${webAppUrl}/_app/version.json`,
    env: {
      HOST: "127.0.0.1",
      PORT: new URL(webAppUrl).port,
      SERVER_BASE_URL: serverStubUrl,
    },
    reuseExistingServer: false,
  },
});
