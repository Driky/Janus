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

  // The server refuses either client's development default in production, so
  // an app started with one would show the server as down to every visitor;
  // refusing to start says what is wrong at once.
  it.each([
    { label: "the web app's", developmentToken: "dev-only-web-api-token-not-for-production" },
    { label: "the bot's", developmentToken: "dev-only-bot-api-token-not-for-production" },
  ])("refuses to start a production app with $label development token", ({ developmentToken }) => {
    const expectedError = /SERVER_API_TOKEN must not be the development default/;

    expect(() => serverApiToken(developmentToken, { dev: false, building: false })).toThrow(
      expectedError,
    );
  });

  // At least 32 characters, all visible ASCII (0x21 to 0x7E), the rule the
  // server applies: anything else would break the Authorization header, or
  // inject another header into the request. Development checks it too.
  const padding = "t".repeat(32);

  it.each([
    { label: "is shorter than 32 characters", configured: "t".repeat(31) },
    { label: "holds a space", configured: `${padding} ${padding}` },
    { label: "holds a tab", configured: `${padding}\t${padding}` },
    { label: "holds a newline", configured: `${padding}\n${padding}` },
    { label: "holds a delete character", configured: `${padding}\u007f${padding}` },
    { label: "holds a non-ASCII character", configured: `${padding}é${padding}` },
  ])("refuses a SERVER_API_TOKEN that $label", ({ configured }) => {
    const expectedError = /SERVER_API_TOKEN must be at least 32 visible ASCII characters/;

    expect(() => serverApiToken(configured, { dev: true, building: false })).toThrow(expectedError);
  });

  // The error stops the app at start and lands in the deploy logs.
  it("keeps a refused token out of the error message", () => {
    const sentinel = "sentinel-web-api-token-0123456789abcdef";
    const configured = `${sentinel} `;

    expect(() => serverApiToken(configured, { dev: false, building: false })).toThrow(
      expect.objectContaining({ message: expect.not.stringContaining(sentinel) }),
    );
  });
});
