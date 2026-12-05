import { describe, expect, it } from "vite-plus/test";

import { createServerClient } from "./client";

describe("server client", () => {
  it("sends the API token as a bearer token", async () => {
    const baseUrl = "http://server.test:4000";
    const apiToken = "client-test-api-token-0123456789abcdef";
    const expectedAuthorization = `Bearer ${apiToken}`;
    const authorizations: (string | null)[] = [];
    const fetch = async (request: Request) => {
      authorizations.push(request.headers.get("authorization"));
      return Response.json({ message: "pong" });
    };

    await createServerClient(baseUrl, apiToken, fetch).GET("/api/ping");

    expect(authorizations).toEqual([expectedAuthorization]);
  });
});
