import type { ServerClient } from "./client";

export type ServerStatus = { state: "up"; message: string } | { state: "down" };

// The server answers a ping in milliseconds; past this, the page shows it as
// down instead of keeping the visitor waiting.
const pingTimeoutMs = 3000;

export async function getServerStatus(
  client: ServerClient,
  timeoutMs = pingTimeoutMs,
): Promise<ServerStatus> {
  try {
    const { data, response } = await client.GET("/api/ping", {
      signal: AbortSignal.timeout(timeoutMs),
    });
    if (data === undefined) {
      console.warn(
        "The server answered /api/ping with an error status; showing it as down.",
        response.status,
      );
      return { state: "down" };
    }
    return { state: "up", message: data.message };
  } catch (error) {
    console.warn("The request to /api/ping failed; showing the server as down.", error);
    return { state: "down" };
  }
}
