import type { ServerClient } from "./client";

export async function getServerStatus(client: ServerClient): Promise<void> {
  await client.GET("/api/ping");
}
