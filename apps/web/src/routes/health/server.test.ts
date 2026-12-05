import { describe, expect, it } from "vite-plus/test";

import { GET } from "./+server";

type RequestEvent = Parameters<typeof GET>[0];

describe("health check", () => {
  it("reports the web app as healthy without asking the server", async () => {
    const expectedStatus = 200;
    const expectedBody = "ok";
    const expectedContentType = "text/plain; charset=utf-8";
    const requestedUrls: string[] = [];
    const fetch = async (request: Request) => {
      requestedUrls.push(request.url);
      return new Response(null, { status: 503 });
    };

    const response = await GET({ fetch } as unknown as RequestEvent);

    expect({
      status: response.status,
      body: await response.text(),
      contentType: response.headers.get("content-type"),
      requestedUrls,
    }).toEqual({
      status: expectedStatus,
      body: expectedBody,
      contentType: expectedContentType,
      requestedUrls: [],
    });
  });

  it("tells caches not to store the answer", async () => {
    const expectedCacheControl = "no-store";

    const response = await GET({} as RequestEvent);

    expect(response.headers.get("cache-control")).toBe(expectedCacheControl);
  });
});
