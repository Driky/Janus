import { describe, expect, it } from "vite-plus/test";

import { serverBaseUrl } from "./server-base-url";

describe("server base URL", () => {
  it("uses the URL set in SERVER_BASE_URL", () => {
    const configuredUrl = "http://server:4000";

    const baseUrl = serverBaseUrl(configuredUrl, { dev: false });

    expect(baseUrl).toBe(configuredUrl);
  });

  it("falls back to the local Phoenix server in development", () => {
    const localServerUrl = "http://localhost:4000";

    const baseUrl = serverBaseUrl(undefined, { dev: true });

    expect(baseUrl).toBe(localServerUrl);
  });

  it.each([
    { label: "unset", configured: undefined },
    { label: "empty", configured: "" },
  ])("refuses to guess outside development when SERVER_BASE_URL is $label", ({ configured }) => {
    const expectedError = /SERVER_BASE_URL is not set/;

    expect(() => serverBaseUrl(configured, { dev: false })).toThrow(expectedError);
  });
});
