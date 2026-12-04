import { type ConsoleMessage, expect, test } from "@playwright/test";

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
