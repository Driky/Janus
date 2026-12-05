import { requestJson } from "./http.ts";
import { field } from "./json.ts";

// The GitHub environment the release records its deployments in.
export const ENVIRONMENT = "production";

// The parts of GitHub's REST API a release uses: its deployments, which
// record the commit each service was last deployed from.
export type GitHub = {
  // The commit of the newest deployment for `task` that succeeded, or null.
  lastDeployedSha(task: string): Promise<string | null>;
};

export type GitHubOptions = {
  // https://api.github.com, or $GITHUB_API_URL on GitHub Enterprise.
  readonly apiUrl: string;
  // owner/name
  readonly repository: string;
  readonly token: string;
  readonly fetch: typeof fetch;
};

export function gitHubApi({ apiUrl, repository, token, fetch }: GitHubOptions): GitHub {
  const get = (path: string): Promise<unknown> =>
    requestJson(fetch, `${apiUrl}/repos/${repository}${path}`, {
      method: "GET",
      headers: {
        authorization: `Bearer ${token}`,
        accept: "application/vnd.github+json",
        "x-github-api-version": "2022-11-28",
      },
    });

  return {
    // Only the first page, the newest 100 deployments of the task: a
    // service that has not deployed successfully in its last 100 attempts
    // counts as never deployed, which redeploys it, the safe way to err.
    // Success anywhere in a deployment's statuses counts, not only in its
    // latest one, which GitHub may later set to inactive.
    lastDeployedSha: async (task) => {
      const query = new URLSearchParams({ environment: ENVIRONMENT, task, per_page: "100" });
      const deployments = await get(`/deployments?${query}`);
      for (const deployment of Array.isArray(deployments) ? deployments : []) {
        const id = field(deployment, "id");
        const sha = field(deployment, "sha");
        const statuses = await get(`/deployments/${String(id)}/statuses?per_page=100`);
        const succeeded =
          Array.isArray(statuses) &&
          statuses.some((status) => field(status, "state") === "success");
        if (succeeded && typeof sha === "string") {
          return sha;
        }
      }
      return null;
    },
  };
}
