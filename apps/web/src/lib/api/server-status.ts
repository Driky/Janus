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
    const { data } = await client.GET("/api/ping", { signal: AbortSignal.timeout(timeoutMs) });
    if (data === undefined) {
      return { state: "down" };
    }
    return { state: "up", message: data.message };
  } catch {
    return { state: "down" };
  }
}
