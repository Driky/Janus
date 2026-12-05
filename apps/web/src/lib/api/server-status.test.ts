import { inspect } from "node:util";
import { afterEach, beforeEach, describe, expect, it, vi } from "vite-plus/test";

import { createServerClient } from "./client";
import { getServerStatus } from "./server-status";

describe("server status", () => {
  const apiToken = "status-test-api-token-0123456789abcdef";

  beforeEach(() => {
    vi.spyOn(console, "warn").mockImplementation(() => {});
  });

  afterEach(() => {
    vi.restoreAllMocks();
  });

  it("asks the ping endpoint at the server's base URL", async () => {
    const baseUrl = "http://server.test:4000";
    const expectedUrl = "http://server.test:4000/api/ping";
    const expectedMethod = "GET";
    const requests: Request[] = [];
    const fetch = async (request: Request) => {
      requests.push(request);
      return Response.json({ message: "pong" });
    };

    await getServerStatus(createServerClient(baseUrl, apiToken, fetch));

    expect(requests.map(({ method, url }) => ({ method, url }))).toEqual([
      { method: expectedMethod, url: expectedUrl },
    ]);
  });

  it("reports the server as up with the message it answered", async () => {
    const baseUrl = "http://server.test:4000";
    const answer = { message: "pong" } as const;
    const fetch = async () => Response.json(answer);

    const status = await getServerStatus(createServerClient(baseUrl, apiToken, fetch));

    expect(status).toEqual({ state: "up", message: answer.message });
  });

  it("reports the server as down when it answers with an error status", async () => {
    const baseUrl = "http://server.test:4000";
    const errorStatus = 502;
    const fetch = async () => new Response("Bad Gateway", { status: errorStatus });

    const status = await getServerStatus(createServerClient(baseUrl, apiToken, fetch));

    expect(status).toEqual({ state: "down" });
  });

  it("reports the server as down when the request fails", async () => {
    const baseUrl = "http://server.test:4000";
    const failure = new TypeError("fetch failed", { cause: new Error("connect ECONNREFUSED") });
    const fetch = async () => {
      throw failure;
    };

    const status = await getServerStatus(createServerClient(baseUrl, apiToken, fetch));

    expect(status).toEqual({ state: "down" });
  });

  it("reports the server as down when it does not answer in time", async () => {
    const baseUrl = "http://server.test:4000";
    const timeoutMs = 10;
    const fetch = (request: Request) =>
      new Promise<Response>((_resolve, reject) => {
        request.signal.addEventListener("abort", () => reject(request.signal.reason));
      });

    const status = await getServerStatus(createServerClient(baseUrl, apiToken, fetch), timeoutMs);

    expect(status).toEqual({ state: "down" });
  });

  const failure = new TypeError("fetch failed", {
    cause: Object.assign(new Error("connect ECONNREFUSED"), { code: "ECONNREFUSED" }),
  });

  it.each([
    {
      label: "an error status",
      fetch: async () => new Response("Bad Gateway", { status: 502 }),
      expectedDetail: 502,
    },
    {
      label: "a failed request",
      fetch: async () => {
        throw failure;
      },
      expectedDetail: "TypeError: fetch failed (cause: ECONNREFUSED: connect ECONNREFUSED)",
    },
  ])("logs why the server counts as down after $label", async ({ fetch, expectedDetail }) => {
    const baseUrl = "http://server.test:4000";

    await getServerStatus(createServerClient(baseUrl, apiToken, fetch));

    expect(console.warn).toHaveBeenCalledWith(expect.any(String), expectedDetail);
  });

  // The web README's troubleshooting relies on the log naming the host that
  // did not resolve or answer, such as a missing network alias.
  it("logs the host a failed request tried", async () => {
    const baseUrl = "http://janus-server:4000";
    const host = "janus-server";
    const fetch = async () => {
      throw new TypeError("fetch failed", {
        cause: Object.assign(new Error(`getaddrinfo ENOTFOUND ${host}`), { code: "ENOTFOUND" }),
      });
    };

    await getServerStatus(createServerClient(baseUrl, apiToken, fetch));

    expect(console.warn).toHaveBeenCalledWith(expect.any(String), expect.stringContaining(host));
  });

  it("logs the server rejecting the API token as such", async () => {
    const baseUrl = "http://server.test:4000";
    const unauthorizedStatus = 401;
    const expectedLine =
      "The server rejected the web app's API token (401); check SERVER_API_TOKEN. Showing it as down.";
    const fetch = async () =>
      Response.json({ errors: { detail: "Unauthorized" } }, { status: unauthorizedStatus });

    await getServerStatus(createServerClient(baseUrl, apiToken, fetch));

    expect(console.warn).toHaveBeenCalledWith(expectedLine);
  });

  it("reports the server as down when it rejects the API token", async () => {
    const baseUrl = "http://server.test:4000";
    const unauthorizedStatus = 401;
    const fetch = async () =>
      Response.json({ errors: { detail: "Unauthorized" } }, { status: unauthorizedStatus });

    const status = await getServerStatus(createServerClient(baseUrl, apiToken, fetch));

    expect(status).toEqual({ state: "down" });
  });

  it.each([
    {
      label: "the server rejects it",
      fetch: async () => Response.json({ errors: { detail: "Unauthorized" } }, { status: 401 }),
    },
    {
      label: "the request fails",
      fetch: async () => {
        throw new TypeError("fetch failed", { cause: new Error("connect ECONNREFUSED") });
      },
    },
    // A fetch wrapper or middleware may attach the request to its error, and
    // inspecting the request prints its Authorization header.
    {
      label: "the request fails with the request as its cause",
      fetch: async (request: Request) => {
        throw new TypeError("fetch failed", { cause: request });
      },
    },
  ])("keeps the API token out of the log when $label", async ({ fetch }) => {
    const baseUrl = "http://server.test:4000";

    await getServerStatus(createServerClient(baseUrl, apiToken, fetch));

    expect(inspect(vi.mocked(console.warn).mock.calls, { depth: Infinity })).not.toContain(
      apiToken,
    );
  });

  // openapi-fetch returns no data for a 204 or an empty success, which is
  // not an error status: the log has to say what really happened.
  it("logs a success without a body as such, not as an error status", async () => {
    const baseUrl = "http://server.test:4000";
    const emptySuccessStatus = 204;
    const expectedCause = "without a PingResponse body";
    const fetch = async () => new Response(null, { status: emptySuccessStatus });

    await getServerStatus(createServerClient(baseUrl, apiToken, fetch));

    expect(console.warn).toHaveBeenCalledWith(
      expect.stringContaining(expectedCause),
      emptySuccessStatus,
    );
  });

  // openapi-fetch does not check a body against the spec, so a server that
  // answers 200 with something else would otherwise count as up.
  it("reports the server as down when a success body is not a PingResponse", async () => {
    const baseUrl = "http://server.test:4000";
    const unexpectedBody = { status: "ok" };
    const fetch = async () => Response.json(unexpectedBody);

    const status = await getServerStatus(createServerClient(baseUrl, apiToken, fetch));

    expect(status).toEqual({ state: "down" });
  });
});
