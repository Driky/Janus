import { requestJson } from "./http.ts";

// The parts of Coolify's API (v4.7.10, under /api/v1) a deploy uses.
export type Coolify = {
  // Starts a deploy of the application and returns the deployment's UUID.
  deploy(applicationUuid: string): Promise<string>;
};

export type CoolifyOptions = {
  readonly baseUrl: string;
  readonly token: string;
  readonly fetch: typeof fetch;
};

export function coolifyApi({ baseUrl, token, fetch }: CoolifyOptions): Coolify {
  const request = (method: string, path: string): Promise<unknown> =>
    requestJson(fetch, `${baseUrl}/api/v1${path}`, {
      method,
      headers: { authorization: `Bearer ${token}`, accept: "application/json" },
    });

  return {
    // force=true is required. Coolify cannot read SHA-256 commit IDs, so it
    // records every commit as HEAD and tags every image `:HEAD`; without
    // force it finds that image and runs the old code again. The deploy
    // endpoint takes POST only.
    deploy: async (applicationUuid) => {
      const query = new URLSearchParams({ uuid: applicationUuid, force: "true" });
      const answer = (await request("POST", `/deploy?${query}`)) as {
        deployments: { deployment_uuid: string }[];
      };
      return answer.deployments[0]!.deployment_uuid;
    },
  };
}
