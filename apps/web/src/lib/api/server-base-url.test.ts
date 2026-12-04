import { describe, expect, it } from "vite-plus/test";

import { serverBaseUrl } from "./server-base-url";

describe("server base URL", () => {
  it("uses the URL set in SERVER_BASE_URL", () => {
    const configuredUrl = "http://server:4000";

    const baseUrl = serverBaseUrl(configuredUrl, { dev: false, building: false });

    expect(baseUrl).toBe(configuredUrl);
  });

  // While building, SvelteKit validates every variable, but reads dynamic ones
  // again when the built app starts, so a build needs no server URL.
  it.each([
    { label: "in development", dev: true, building: false },
    { label: "while building", dev: false, building: true },
  ])("falls back to the local Phoenix server $label", ({ dev, building }) => {
    const localServerUrl = "http://localhost:4000";

    const baseUrl = serverBaseUrl(undefined, { dev, building });

    expect(baseUrl).toBe(localServerUrl);
  });

  it.each([
    { label: "unset", configured: undefined },
    { label: "empty", configured: "" },
  ])(
    "refuses to guess in a running production app when SERVER_BASE_URL is $label",
    ({ configured }) => {
      const expectedError = /SERVER_BASE_URL is not set/;

      expect(() => serverBaseUrl(configured, { dev: false, building: false })).toThrow(
        expectedError,
      );
    },
  );
});
