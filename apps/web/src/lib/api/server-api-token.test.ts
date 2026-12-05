import { describe, expect, it } from "vite-plus/test";

import { serverApiToken } from "./server-api-token";

describe("server API token", () => {
  it("uses the token set in SERVER_API_TOKEN", () => {
    const configuredToken = "prod-web-api-token-0123456789abcdef";

    const token = serverApiToken(configuredToken, { dev: false, building: false });

    expect(token).toBe(configuredToken);
  });
});
