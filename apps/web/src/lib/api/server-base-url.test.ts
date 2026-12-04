import { describe, expect, it } from "vite-plus/test";

import { serverBaseUrl } from "./server-base-url";

describe("server base URL", () => {
  it("uses the URL set in SERVER_BASE_URL", () => {
    const configuredUrl = "http://server:4000";
    const env = { SERVER_BASE_URL: configuredUrl };

    const baseUrl = serverBaseUrl(env, { dev: false });

    expect(baseUrl).toBe(configuredUrl);
  });

  it("falls back to the local Phoenix server in development", () => {
    const localServerUrl = "http://localhost:4000";
    const env = {};

    const baseUrl = serverBaseUrl(env, { dev: true });

    expect(baseUrl).toBe(localServerUrl);
  });

  it.each([
    { label: "unset", env: {} },
    { label: "empty", env: { SERVER_BASE_URL: "" } },
  ])("refuses to guess outside development when SERVER_BASE_URL is $label", ({ env }) => {
    const expectedError = /SERVER_BASE_URL is not set/;

    expect(() => serverBaseUrl(env, { dev: false })).toThrow(expectedError);
  });
});
