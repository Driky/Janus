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
});
