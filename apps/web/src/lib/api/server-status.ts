import type { ServerClient } from "./client";

export type ServerStatus = { state: "up"; message: string };

export async function getServerStatus(client: ServerClient): Promise<ServerStatus> {
  const { data } = await client.GET("/api/ping");
  return { state: "up", message: data!.message };
}
