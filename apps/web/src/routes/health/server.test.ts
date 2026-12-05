import { afterEach, describe, expect, it, vi } from "vite-plus/test";

import { GET } from "./+server";

type RequestEvent = Parameters<typeof GET>[0];

describe("health check", () => {
  afterEach(() => {
    vi.unstubAllGlobals();
  });

  // The server could be asked through SvelteKit's fetch or through the global
  // one, so both answer as a server that is down and both must stay unused.
  it("reports the web app as healthy without asking the server", async () => {
    const expectedStatus = 200;
    const expectedBody = "ok";
    const expectedContentType = "text/plain; charset=utf-8";
    const serverDown = () => Promise.resolve(new Response(null, { status: 503 }));
    const eventFetch = vi.fn(serverDown);
    const globalFetch = vi.fn(serverDown);
    vi.stubGlobal("fetch", globalFetch);

    const response = await GET({ fetch: eventFetch } as unknown as RequestEvent);

    expect({
      status: response.status,
      body: await response.text(),
      contentType: response.headers.get("content-type"),
      eventFetchCalls: eventFetch.mock.calls,
      globalFetchCalls: globalFetch.mock.calls,
    }).toEqual({
      status: expectedStatus,
      body: expectedBody,
      contentType: expectedContentType,
      eventFetchCalls: [],
      globalFetchCalls: [],
    });
  });

  it("tells caches not to store the answer", async () => {
    const expectedCacheControl = "no-store";

    const response = await GET({} as RequestEvent);

    expect(response.headers.get("cache-control")).toBe(expectedCacheControl);
  });
});
