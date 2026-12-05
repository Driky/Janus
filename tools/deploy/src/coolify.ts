import { requestJson } from "./http.ts";

// The parts of Coolify's API (v4.7.10, under /api/v1) a deploy uses.
export type Application = {
  // The branch the resource builds from.
  readonly gitBranch: string;
  // Its Watch paths setting, one pattern per entry.
  readonly watchPaths: readonly string[];
  // "running:healthy", "running:unknown", "exited:unhealthy", ...
  readonly status: string;
};

export type Deployment = {
  // "queued", "in_progress", "finished", "failed", "cancelled-by-user", ...
  readonly status: string;
  // The deployment's page in the dashboard, when Coolify gives it.
  readonly url: string | null;
};

export type Coolify = {
  application(applicationUuid: string): Promise<Application>;
  // Starts a deploy of the application and returns the deployment's UUID.
  deploy(applicationUuid: string): Promise<string>;
  deployment(deploymentUuid: string): Promise<Deployment>;
};

export type CoolifyOptions = {
  readonly baseUrl: string;
  readonly token: string;
  readonly fetch: typeof fetch;
  readonly requestTimeoutMs?: number;
};

export function coolifyApi({ baseUrl, token, fetch, requestTimeoutMs }: CoolifyOptions): Coolify {
  const request = (method: string, path: string): Promise<unknown> =>
    requestJson(
      fetch,
      `${baseUrl}/api/v1${path}`,
      { method, headers: { authorization: `Bearer ${token}`, accept: "application/json" } },
      requestTimeoutMs,
    );

  return {
    application: async (applicationUuid) => {
      const answer = await request("GET", `/applications/${applicationUuid}`);
      const watchPaths = stringField(answer, "watch_paths")
        .split(/\r?\n/)
        .map((line) => line.trim())
        .filter((line) => line !== "");
      return {
        gitBranch: stringField(answer, "git_branch"),
        watchPaths,
        status: stringField(answer, "status"),
      };
    },
    // force=true is required. Coolify cannot read SHA-256 commit IDs, so it
    // records every commit as HEAD and tags every image `:HEAD`; without
    // force it finds that image and runs the old code again. The deploy
    // endpoint takes POST only.
    deploy: async (applicationUuid) => {
      const query = new URLSearchParams({ uuid: applicationUuid, force: "true" });
      const answer = await request("POST", `/deploy?${query}`);
      const deploymentUuid = deploymentUuidOf(answer);
      if (deploymentUuid === null) {
        const text = JSON.stringify(answer);
        throw new Error(
          `Coolify started no deployment of ${applicationUuid}. It answered: ${text}`,
        );
      }
      return deploymentUuid;
    },
    // The answer also holds the build log (`logs`), which may show secrets
    // the build printed; it is never read.
    deployment: async (deploymentUuid) => {
      const answer = await request("GET", `/deployments/${deploymentUuid}`);
      const path = stringField(answer, "deployment_url");
      return {
        status: stringField(answer, "status"),
        url: path === "" ? null : `${baseUrl}${path}`,
      };
    },
  };
}

// The UUID in `{"deployments": [{"deployment_uuid": ...}]}`, or null.
function deploymentUuidOf(answer: unknown): string | null {
  const deployments = isRecord(answer) ? answer["deployments"] : undefined;
  const first: unknown = Array.isArray(deployments) ? deployments[0] : undefined;
  const uuid = isRecord(first) ? first["deployment_uuid"] : undefined;
  return typeof uuid === "string" && uuid !== "" ? uuid : null;
}

// A string field of a JSON object, or "" when it is missing or not a string
// (Coolify answers null for an empty setting).
function stringField(answer: unknown, name: string): string {
  const value = isRecord(answer) ? answer[name] : undefined;
  return typeof value === "string" ? value : "";
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}
