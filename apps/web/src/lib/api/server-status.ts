import type { ServerClient } from "./client";

export type ServerStatus = { state: "up"; message: string } | { state: "down" };

export async function getServerStatus(client: ServerClient): Promise<ServerStatus> {
  try {
    const { data } = await client.GET("/api/ping");
    if (data === undefined) {
      return { state: "down" };
    }
    return { state: "up", message: data.message };
  } catch {
    return { state: "down" };
  }
}
