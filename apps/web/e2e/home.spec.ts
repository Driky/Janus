import { type ConsoleMessage, expect, test } from "@playwright/test";

import { serverApiToken } from "./api-token.ts";

test("renders the home page with the server's answer to a ping", async ({ page }) => {
  const expectedHeading = "Janus";
  const statusRegion = "Server status";
  const expectedStatus = "Up: the server answered pong to a ping.";

  await page.goto("/");

  await expect(page.getByRole("heading", { level: 1 })).toHaveText(expectedHeading);
  await expect(page.getByRole("region", { name: statusRegion })).toContainText(expectedStatus);
});

test("runs the home page in the browser without errors", async ({ page }) => {
  const uncaughtErrors: string[] = [];
  const consoleMessages: ConsoleMessage[] = [];
  page.on("pageerror", (error) => uncaughtErrors.push(error.message));
  page.on("console", (message) => consoleMessages.push(message));

  await page.goto("/", { waitUntil: "networkidle" });

  const consoleErrors = consoleMessages
    .filter((message) => message.type() === "error")
    .map((message) => message.text());
  expect({ uncaughtErrors, consoleErrors }).toEqual({ uncaughtErrors: [], consoleErrors: [] });
});

// The web app's server sends the token to the server; nothing it serves the
// browser (the page, its scripts, styles and data) may hold it.
test("sends the browser nothing that holds the API token", async ({ page }) => {
  const expectedResourceTypes = ["document", "script"];
  const received: Promise<{ url: string; resourceType: string; body: string }>[] = [];
  page.on("response", (response) => {
    // A redirect has no body to hold the token, and Playwright rejects
    // text() on one, which would fail the test for no leak. The response it
    // leads to is received and checked on its own.
    const status = response.status();
    if (status >= 300 && status < 400) {
      return;
    }
    received.push(
      response.text().then((body) => ({
        url: response.url(),
        resourceType: response.request().resourceType(),
        body,
      })),
    );
  });

  await page.goto("/", { waitUntil: "networkidle" });

  const responses = await Promise.all(received);
  const resourceTypes = new Set(responses.map(({ resourceType }) => resourceType));
  const holdingToken = responses
    .filter(({ body }) => body.includes(serverApiToken))
    .map(({ url }) => url);
  expect({
    coversPageAndScripts: expectedResourceTypes.every((type) => resourceTypes.has(type)),
    holdingToken,
  }).toEqual({ coversPageAndScripts: true, holdingToken: [] });
});
