import type { components } from "client_ts";
import { once } from "node:events";
import { createServer } from "node:http";

import { serverApiToken } from "./api-token.ts";
import { serverStubPort } from "./ports.ts";

type PingResponse = components["schemas"]["PingResponse"];
type ErrorResponse = components["schemas"]["ErrorResponse"];

const host = "127.0.0.1";

/** Base URL the web app under test calls instead of the Phoenix server. */
export const serverStubUrl = `http://${host}:${serverStubPort}`;

const pong: PingResponse = { message: "pong" };
const unauthorized: ErrorResponse = { errors: { detail: "Unauthorized" } };
const expectedAuthorization = `Bearer ${serverApiToken}`;

/**
 * Playwright global setup: answers `GET /api/ping` the way the server does,
 * so the smoke test sees the server as up without running Phoenix and
 * Postgres. Like the server, it answers 401 with the `ErrorResponse` body
 * unless the request carries the web app's API token, so the page shows the
 * server as up only when the web app sends it. Returns the teardown that
 * stops it.
 */
export default async function startServerStub(): Promise<() => Promise<void>> {
  const server = createServer((request, response) => {
    if (request.method === "GET" && request.url === "/api/ping") {
      if (request.headers.authorization !== expectedAuthorization) {
        response.writeHead(401, {
          "content-type": "application/json",
          "www-authenticate": "Bearer",
        });
        response.end(JSON.stringify(unauthorized));
        return;
      }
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
