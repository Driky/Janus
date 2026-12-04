import { describe, expect, it } from "vite-plus/test";

import { createServerClient } from "./client";
import { getServerStatus } from "./server-status";

describe("server status", () => {
  it("asks the ping endpoint at the server's base URL", async () => {
    const baseUrl = "http://server.test:4000";
    const expectedUrl = "http://server.test:4000/api/ping";
    const expectedMethod = "GET";
    const requests: Request[] = [];
    const fetch = async (request: Request) => {
      requests.push(request);
      return Response.json({ message: "pong" });
    };

    await getServerStatus(createServerClient(baseUrl, fetch));

    expect(requests.map(({ method, url }) => ({ method, url }))).toEqual([
      { method: expectedMethod, url: expectedUrl },
    ]);
  });

  it("reports the server as up with the message it answered", async () => {
    const baseUrl = "http://server.test:4000";
    const answer = { message: "pong" } as const;
    const fetch = async () => Response.json(answer);

    const status = await getServerStatus(createServerClient(baseUrl, fetch));

    expect(status).toEqual({ state: "up", message: answer.message });
  });

  it("reports the server as down when it answers with an error status", async () => {
    const baseUrl = "http://server.test:4000";
    const errorStatus = 502;
    const fetch = async () => new Response("Bad Gateway", { status: errorStatus });

    const status = await getServerStatus(createServerClient(baseUrl, fetch));

    expect(status).toEqual({ state: "down" });
  });

  it("reports the server as down when the request fails", async () => {
    const baseUrl = "http://server.test:4000";
    const failure = new TypeError("fetch failed", { cause: new Error("connect ECONNREFUSED") });
    const fetch = async () => {
      throw failure;
    };

    const status = await getServerStatus(createServerClient(baseUrl, fetch));

    expect(status).toEqual({ state: "down" });
  });

  it("reports the server as down when it does not answer in time", async () => {
    const baseUrl = "http://server.test:4000";
    const timeoutMs = 10;
    const fetch = (request: Request) =>
      new Promise<Response>((_resolve, reject) => {
        request.signal.addEventListener("abort", () => reject(request.signal.reason));
      });

    const status = await getServerStatus(createServerClient(baseUrl, fetch), timeoutMs);

    expect(status).toEqual({ state: "down" });
  });
});
