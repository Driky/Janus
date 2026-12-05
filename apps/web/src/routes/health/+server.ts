import type { RequestHandler } from "./$types";

// The container health check Coolify runs. It answers from the web app alone
// and never asks the server, so a server outage does not mark the web app
// unhealthy or block its deploys; the home page shows the server's status.
// no-store keeps a cache from answering for a container that is down.
export const GET: RequestHandler = () =>
  new Response("ok", {
    headers: { "content-type": "text/plain; charset=utf-8", "cache-control": "no-store" },
  });
