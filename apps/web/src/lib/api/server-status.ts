import type { components } from "client_ts";

import type { ServerClient } from "./client";

type ServerStatus = { state: "up"; message: string } | { state: "down" };

type PingResponse = components["schemas"]["PingResponse"];

// The server answers a ping in milliseconds; past this, the page shows it as
// down instead of keeping the visitor waiting.
const pingTimeoutMs = 3000;

const unauthorizedStatus = 401;

export async function getServerStatus(
  client: ServerClient,
  timeoutMs = pingTimeoutMs,
): Promise<ServerStatus> {
  try {
    const { data, response } = await client.GET("/api/ping", {
      signal: AbortSignal.timeout(timeoutMs),
    });
    // The page shows the same "down" as for any failure; the log says what
    // to fix, without the token.
    if (response.status === unauthorizedStatus) {
      console.warn(
        "The server rejected the web app's API token (401); check SERVER_API_TOKEN. Showing it as down.",
      );
      return { state: "down" };
    }
    if (!response.ok) {
      console.warn(
        "The server answered /api/ping with an error status; showing it as down.",
        response.status,
      );
      return { state: "down" };
    }
    // openapi-fetch gives no data for a 204 or a success with an empty body,
    // and does not check a body it parsed against the spec.
    if (!isPingResponse(data)) {
      console.warn(
        "The server answered /api/ping with a success status but without a PingResponse body; showing it as down.",
        response.status,
      );
      return { state: "down" };
    }
    return { state: "up", message: data.message };
  } catch (error) {
    console.warn(
      "The request to /api/ping failed; showing the server as down.",
      describeFailure(error),
    );
    return { state: "down" };
  }
}

// Never the error itself: its cause may be the request, and inspecting the
// request prints its Authorization header, which holds the token.
function describeFailure(error: unknown): string {
  if (!(error instanceof Error)) {
    return "a thrown value that is not an Error";
  }
  const description = `${error.name}: ${error.message}`;
  const cause = describeCause(error.cause);
  return cause === undefined ? description : `${description} (cause: ${cause})`;
}

// Node's fetch puts the system error in the cause: its code, such as
// ENOTFOUND, and its message, which names the host and port it tried. A cause
// that is not an Error, such as the request, is left out.
function describeCause(cause: unknown): string | undefined {
  if (!(cause instanceof Error)) {
    return undefined;
  }
  const label = "code" in cause ? String(cause.code) : cause.name;
  return `${label}: ${cause.message}`;
}

function isPingResponse(body: unknown): body is PingResponse {
  return typeof body === "object" && body !== null && "message" in body && body.message === "pong";
}
