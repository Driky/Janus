import type { components } from "client_ts";
import { once } from "node:events";
import { createServer } from "node:http";

import { serverStubPort } from "./ports.ts";

type PingResponse = components["schemas"]["PingResponse"];

const host = "127.0.0.1";

/** Base URL the web app under test calls instead of the Phoenix server. */
export const serverStubUrl = `http://${host}:${serverStubPort}`;

const pong: PingResponse = { message: "pong" };

/**
 * Playwright global setup: answers `GET /api/ping` the way the server does,
 * so the smoke test sees the server as up without running Phoenix and
 * Postgres. Returns the teardown that stops it.
 */
export default async function startServerStub(): Promise<() => Promise<void>> {
  const server = createServer((request, response) => {
    if (request.method === "GET" && request.url === "/api/ping") {
      response.writeHead(200, { "content-type": "application/json" });
      response.end(JSON.stringify(pong));
      return;
    }
    response.writeHead(404).end();
  });
  server.listen(serverStubPort, host);
  await once(server, "listening");

  return async () => {
    server.close();
    await once(server, "close");
  };
}
