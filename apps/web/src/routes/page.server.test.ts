import { describe, expect, it, vi } from "vite-plus/test";

import { load } from "./+page.server";

vi.mock("$app/env/private", () => ({
  SERVER_BASE_URL: "http://server.test:4000",
  SERVER_API_TOKEN: "page-test-api-token-0123456789abcdef",
}));

type LoadEvent = Parameters<typeof load>[0];

describe("home page load", () => {
  it("asks the configured server for its status through SvelteKit's fetch", async () => {
    const expectedUrl = "http://server.test:4000/api/ping";
    const answer = { message: "pong" } as const;
    const requestedUrls: string[] = [];
    const fetch = async (request: Request) => {
      requestedUrls.push(request.url);
      return Response.json(answer);
    };

    const data = await load({ fetch } as unknown as LoadEvent);

    expect({ data, requestedUrls }).toEqual({
      data: { serverStatus: { state: "up", message: answer.message } },
      requestedUrls: [expectedUrl],
    });
  });

  // The token comes from $app/env/private, which only server code can import.
  it("sends the configured API token to the server", async () => {
    const expectedAuthorization = "Bearer page-test-api-token-0123456789abcdef";
    const authorizations: (string | null)[] = [];
    const fetch = async (request: Request) => {
      authorizations.push(request.headers.get("authorization"));
      return Response.json({ message: "pong" });
    };

    await load({ fetch } as unknown as LoadEvent);

    expect(authorizations).toEqual([expectedAuthorization]);
  });
});
