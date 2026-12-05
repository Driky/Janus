import { describe, expect, it } from "vite-plus/test";

import { gitHubApi } from "./github.ts";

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
});
