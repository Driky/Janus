import { describe, expect, it } from "vite-plus/test";

import { gitHubApi } from "./github.ts";
import { USER_AGENT } from "./http.ts";

const apiUrl = "https://api.github.example";
const repository = "owner/janus";
const token = "github-token";

// SHA-256 commit IDs: 64 hex characters.
const olderSha = "1".repeat(64);
const newerSha = "2".repeat(64);

type Call = { method: string; url: string; body: unknown; authorization: string | null };

// A fetch that answers each URL from `routes` with 200 (or `status`) and
// the route's JSON, and records every request.
function fakeFetch(
  routes: Record<string, unknown>,
  status = 200,
): { fetch: typeof fetch; calls: Call[] } {
  const calls: Call[] = [];
  const fetchFn: typeof fetch = async (input, init) => {
    const url = input instanceof Request ? input.url : input.toString();
    const body = typeof init?.body === "string" ? JSON.parse(init.body) : null;
    const authorization = new Headers(init?.headers).get("authorization");
    calls.push({ method: init?.method ?? "GET", url, body, authorization });
    if (!(url in routes)) {
      return new Response("Not Found", { status: 404 });
    }
    return new Response(JSON.stringify(routes[url]), { status });
  };
  return { fetch: fetchFn, calls };
}

describe("gitHubApi", () => {
  // A deployment whose later status went inactive still counts: success
  // anywhere in its statuses means it was deployed.
  it("finds the commit of the newest deployment that ever succeeded", async () => {
    const deploymentsUrl =
      "https://api.github.example/repos/owner/janus/deployments?environment=production&task=deploy%3Ajanus-server&per_page=100";
    const { fetch } = fakeFetch({
      [deploymentsUrl]: [
        { id: 3, sha: newerSha },
        { id: 2, sha: olderSha },
      ],
      "https://api.github.example/repos/owner/janus/deployments/3/statuses?per_page=100": [
        { state: "failure" },
        { state: "in_progress" },
      ],
      "https://api.github.example/repos/owner/janus/deployments/2/statuses?per_page=100": [
        { state: "inactive" },
        { state: "success" },
        { state: "in_progress" },
      ],
    });

    const sha = await gitHubApi({ apiUrl, repository, token, fetch }).lastDeployedSha(
      "deploy:janus-server",
    );

    expect(sha).toBe(olderSha);
  });

  it("has no record of a service none of whose deployments succeeded", async () => {
    const deploymentsUrl =
      "https://api.github.example/repos/owner/janus/deployments?environment=production&task=deploy%3Ajanus-web&per_page=100";
    const { fetch } = fakeFetch({
      [deploymentsUrl]: [{ id: 4, sha: newerSha }],
      "https://api.github.example/repos/owner/janus/deployments/4/statuses?per_page=100": [
        { state: "failure" },
      ],
    });

    expect(
      await gitHubApi({ apiUrl, repository, token, fetch }).lastDeployedSha("deploy:janus-web"),
    ).toBeNull();
  });

  // An answer of another shape read as "never deployed" would redeploy
  // every service without saying why; failing the read stops the release
  // before it deploys anything.
  it.each([
    {
      label: "the deployments",
      deployments: { message: "Moved Permanently" },
      statuses: [{ state: "success" }],
      expected:
        'GitHub answered the deployments of deploy:janus-server with no list: {"message":"Moved Permanently"}',
    },
    {
      label: "a deployment's statuses",
      deployments: [{ id: 5, sha: newerSha }],
      statuses: { message: "Moved Permanently" },
      expected:
        'GitHub answered the statuses of deployment 5 with no list: {"message":"Moved Permanently"}',
    },
  ])(
    "fails when GitHub answers $label with no list",
    async ({ deployments, statuses, expected }) => {
      const deploymentsUrl =
        "https://api.github.example/repos/owner/janus/deployments?environment=production&task=deploy%3Ajanus-server&per_page=100";
      const { fetch } = fakeFetch({
        [deploymentsUrl]: deployments,
        "https://api.github.example/repos/owner/janus/deployments/5/statuses?per_page=100":
          statuses,
      });

      await expect(
        gitHubApi({ apiUrl, repository, token, fetch }).lastDeployedSha("deploy:janus-server"),
      ).rejects.toThrow(expected);
    },
  );

  // required_contexts is empty because this run's own checks are still
  // running: GitHub's default, every context green, would refuse it. The
  // ref is the branch, which an environment limited to main accepts, and
  // GitHub answers the commit it resolved it to.
  it("creates a production deployment of a branch for a service's task", async () => {
    const deploymentId = 7;
    const { fetch, calls } = fakeFetch(
      {
        "https://api.github.example/repos/owner/janus/deployments": {
          id: deploymentId,
          sha: newerSha,
        },
      },
      201,
    );
    const expectedCall = {
      method: "POST",
      url: "https://api.github.example/repos/owner/janus/deployments",
      authorization: "Bearer github-token",
      body: {
        ref: "main",
        task: "deploy:janus-server",
        environment: "production",
        auto_merge: false,
        required_contexts: [],
        production_environment: true,
        description: "Deploy janus-server",
      },
    };

    const created = await gitHubApi({ apiUrl, repository, token, fetch }).createDeployment({
      ref: "main",
      task: "deploy:janus-server",
      description: "Deploy janus-server",
    });

    expect({ created, calls }).toEqual({
      created: { id: deploymentId, sha: newerSha },
      calls: [expectedCall],
    });
  });

  it("sets a deployment's state with a link to the workflow run", async () => {
    const deploymentId = 7;
    const logUrl = "https://github.example/owner/janus/actions/runs/42";
    const statusesUrl = "https://api.github.example/repos/owner/janus/deployments/7/statuses";
    const { fetch, calls } = fakeFetch({ [statusesUrl]: { id: 1 } }, 201);
    const expectedCalls = [
      {
        method: "POST",
        url: statusesUrl,
        authorization: "Bearer github-token",
        body: { state: "success", log_url: logUrl },
      },
    ];

    await gitHubApi({ apiUrl, repository, token, fetch }).setDeploymentStatus(
      deploymentId,
      "success",
      logUrl,
    );

    expect(calls).toEqual(expectedCalls);
  });

  it("sends a deployment status's description when it has one", async () => {
    const deploymentId = 7;
    const logUrl = "https://github.example/owner/janus/actions/runs/42";
    const description = "main moved on during the deploy";
    const statusesUrl = "https://api.github.example/repos/owner/janus/deployments/7/statuses";
    const { fetch, calls } = fakeFetch({ [statusesUrl]: { id: 1 } }, 201);
    const expectedBody = { state: "error", log_url: logUrl, description };

    await gitHubApi({ apiUrl, repository, token, fetch }).setDeploymentStatus(
      deploymentId,
      "error",
      logUrl,
      description,
    );

    expect(calls.map((call) => call.body)).toEqual([expectedBody]);
  });

  it("reads the commit a branch points at on GitHub", async () => {
    const refUrl = "https://api.github.example/repos/owner/janus/git/ref/heads/main";
    const { fetch } = fakeFetch({
      [refUrl]: { ref: "refs/heads/main", object: { type: "commit", sha: newerSha } },
    });

    expect(await gitHubApi({ apiUrl, repository, token, fetch }).branchSha("main")).toBe(newerSha);
  });

  // GitHub's API refuses a request without a User-Agent.
  it("sends the tool's User-Agent to GitHub", async () => {
    const agents: (string | null)[] = [];
    const fetch: typeof globalThis.fetch = async (_input, init) => {
      agents.push(new Headers(init?.headers).get("user-agent"));
      return new Response(JSON.stringify({ object: { sha: newerSha } }));
    };

    await gitHubApi({ apiUrl, repository, token, fetch }).branchSha("main");

    expect(agents).toEqual([USER_AGENT]);
  });
});
