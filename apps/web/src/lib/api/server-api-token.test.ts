import { describe, expect, it } from "vite-plus/test";

import { serverApiToken } from "./server-api-token";

describe("server API token", () => {
  it("uses the token set in SERVER_API_TOKEN", () => {
    const configuredToken = "prod-web-api-token-0123456789abcdef";

    const token = serverApiToken(configuredToken, { dev: false, building: false });

    expect(token).toBe(configuredToken);
  });

  // The server's development default for WEB_API_TOKEN, so the web app and
  // the server work together in development with nothing set. SvelteKit
  // reads dynamic variables again when the built app starts, so a build
  // needs no token.
  it.each([
    { label: "in development", dev: true, building: false },
    { label: "while building", dev: false, building: true },
  ])("falls back to the development token $label", ({ dev, building }) => {
    const developmentToken = "dev-only-web-api-token-not-for-production";

    const token = serverApiToken(undefined, { dev, building });

    expect(token).toBe(developmentToken);
  });

  it.each([
    { label: "unset", configured: undefined },
    { label: "empty", configured: "" },
  ])("refuses to start a production app when SERVER_API_TOKEN is $label", ({ configured }) => {
    const expectedError = /SERVER_API_TOKEN is not set/;

    expect(() => serverApiToken(configured, { dev: false, building: false })).toThrow(
      expectedError,
    );
  });
});
