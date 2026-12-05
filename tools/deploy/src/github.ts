import { requestJson } from "./http.ts";
import { field } from "./json.ts";

// The GitHub environment the release records its deployments in.
export const ENVIRONMENT = "production";

// The parts of GitHub's REST API a release uses: its deployments, which
// record the commit each service was last deployed from.
export type GitHub = {
  // The commit of the newest deployment for `task` that succeeded, or null.
  lastDeployedSha(task: string): Promise<string | null>;
  // Creates a deployment of `ref` in the environment.
  createDeployment(deployment: DeploymentRequest): Promise<CreatedDeployment>;
  // Adds a status to the deployment; `logUrl` links to the workflow run,
  // and `description`, when given, says why.
  setDeploymentStatus(
    id: number,
    state: DeploymentState,
    logUrl: string,
    description?: string,
  ): Promise<void>;
  // The commit the branch points at on GitHub now.
  branchSha(branch: string): Promise<string>;
};

// `error`: the deploy may have run, but the record cannot say it shipped
// the released commit.
export type DeploymentState = "in_progress" | "success" | "failure" | "error";

export type DeploymentRequest = {
  readonly ref: string;
  readonly task: string;
  readonly description: string;
};

export type CreatedDeployment = {
  readonly id: number;
  // The commit GitHub resolved the ref to.
  readonly sha: string;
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
  const request = (method: string, path: string, body?: unknown): Promise<unknown> =>
    requestJson(fetch, `${apiUrl}/repos/${repository}${path}`, {
      method,
      headers: {
        authorization: `Bearer ${token}`,
        accept: "application/vnd.github+json",
        "x-github-api-version": "2022-11-28",
        "content-type": "application/json",
      },
      body: body === undefined ? undefined : JSON.stringify(body),
    });
  const get = (path: string): Promise<unknown> => request("GET", path);

  return {
    // Only the first page, the newest 100 deployments of the task: a
    // service that has not deployed successfully in its last 100 attempts
    // counts as never deployed, which redeploys it, the safe way to err.
    // Success anywhere in a deployment's statuses counts, not only in its
    // latest one, which GitHub may later set to inactive.
    lastDeployedSha: async (task) => {
      const query = new URLSearchParams({ environment: ENVIRONMENT, task, per_page: "100" });
      const deployments = listOf(await get(`/deployments?${query}`), `the deployments of ${task}`);
      for (const deployment of deployments) {
        const id = field(deployment, "id");
        const sha = field(deployment, "sha");
        const statuses = listOf(
          await get(`/deployments/${String(id)}/statuses?per_page=100`),
          `the statuses of deployment ${String(id)}`,
        );
        const succeeded = statuses.some((status) => field(status, "state") === "success");
        if (succeeded && typeof sha === "string") {
          return sha;
        }
      }
      return null;
    },
    // auto_merge off: the release deploys exactly this commit. No required
    // contexts: this run's own checks are still running, and GitHub's
    // default (every context green) would refuse the deployment.
    createDeployment: async ({ ref, task, description }) => {
      const answer = await request("POST", "/deployments", {
        ref,
        task,
        environment: ENVIRONMENT,
        auto_merge: false,
        required_contexts: [],
        production_environment: true,
        description,
      });
      const id = field(answer, "id");
      const sha = field(answer, "sha");
      if (typeof id !== "number" || typeof sha !== "string") {
        throw new Error(
          `GitHub created no deployment for ${task}. It answered: ${JSON.stringify(answer)}`,
        );
      }
      return { id, sha };
    },
    branchSha: async (branch) => {
      const answer = await get(`/git/ref/heads/${branch}`);
      const sha = field(field(answer, "object"), "sha");
      if (typeof sha !== "string") {
        throw new Error(
          `GitHub gave no commit for the branch ${branch}. It answered: ${JSON.stringify(answer)}`,
        );
      }
      return sha;
    },
    setDeploymentStatus: async (id, state, logUrl, description) => {
      await request("POST", `/deployments/${id}/statuses`, {
        state,
        log_url: logUrl,
        description,
      });
    },
  };
}

// The answer as a list, or an error naming `what` GitHub answered with
// something else: read as an empty list, it would say "never deployed".
function listOf(answer: unknown, what: string): unknown[] {
  if (!Array.isArray(answer)) {
    throw new Error(`GitHub answered ${what} with no list: ${JSON.stringify(answer)}`);
  }
  return answer;
}
