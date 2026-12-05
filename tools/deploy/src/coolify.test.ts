import { describe, expect, it } from "vite-plus/test";

import { coolifyApi } from "./coolify.ts";
import { USER_AGENT } from "./http.ts";

const baseUrl = "https://coolify.example.com";
const token = "coolify-token";
const applicationUuid = "server-uuid";
const deploymentUuid = "deployment-uuid";

type Call = { url: string; method: string; authorization: string | null };

// A fetch that records each request and answers every one with `status` and
// `body` (a string is sent as it is, anything else as JSON).
function fakeFetch(status: number, body: unknown): { fetch: typeof fetch; calls: Call[] } {
  const calls: Call[] = [];
  const fetchFn: typeof fetch = async (input, init) => {
    const headers = new Headers(init?.headers);
    calls.push({
      url: input instanceof Request ? input.url : input.toString(),
      method: init?.method ?? "GET",
      authorization: headers.get("authorization"),
    });
    const text = typeof body === "string" ? body : JSON.stringify(body);
    return new Response(text, { status });
  };
  return { fetch: fetchFn, calls };
}

describe("coolifyApi", () => {
  it("starts a forced deploy with a POST and returns the deployment's UUID", async () => {
    const answer = {
      deployments: [
        {
          message: "Application deployment queued.",
          resource_uuid: applicationUuid,
          deployment_uuid: deploymentUuid,
        },
      ],
    };
    const { fetch, calls } = fakeFetch(200, answer);
    const expectedCall = {
      url: "https://coolify.example.com/api/v1/deploy?uuid=server-uuid&force=true",
      method: "POST",
      authorization: "Bearer coolify-token",
    };

    const started = await coolifyApi({ baseUrl, token, fetch }).deploy(applicationUuid);

    expect({ started, calls }).toEqual({ started: deploymentUuid, calls: [expectedCall] });
  });

  it("fails when Coolify answers without a deployment UUID", async () => {
    const answer = {
      deployments: [{ message: "Deployment already queued.", resource_uuid: applicationUuid }],
    };
    const { fetch } = fakeFetch(200, answer);
    const expected =
      'Coolify started no deployment of server-uuid. It answered: {"deployments":[{"message":"Deployment already queued.","resource_uuid":"server-uuid"}]}';

    await expect(coolifyApi({ baseUrl, token, fetch }).deploy(applicationUuid)).rejects.toThrow(
      expected,
    );
  });

  // 429 is how Coolify says its deployment queue is full.
  it("fails with the status and the body Coolify answered an error with", async () => {
    const status = 429;
    const { fetch } = fakeFetch(status, { message: "Deployment queue is full." });
    const expected = {
      status,
      message:
        'POST https://coolify.example.com/api/v1/deploy?uuid=server-uuid&force=true answered 429: {"message":"Deployment queue is full."}',
    };

    await expect(
      coolifyApi({ baseUrl, token, fetch }).deploy(applicationUuid),
    ).rejects.toMatchObject(expected);
  });

  it("fails without a status when no answer comes back", async () => {
    const failing: typeof fetch = async () => {
      throw new TypeError("fetch failed");
    };
    const expected = {
      status: null,
      message:
        "POST https://coolify.example.com/api/v1/deploy?uuid=server-uuid&force=true failed: fetch failed",
    };

    await expect(
      coolifyApi({ baseUrl, token, fetch: failing }).deploy(applicationUuid),
    ).rejects.toMatchObject(expected);
  });

  // Node's fetch rejects with "fetch failed" and keeps the reason in `cause`.
  it("names the cause of a request that got no answer", async () => {
    const failing: typeof fetch = async () => {
      throw new TypeError("fetch failed", {
        cause: new Error("connect ECONNREFUSED 127.0.0.1:443"),
      });
    };
    const expected =
      "POST https://coolify.example.com/api/v1/deploy?uuid=server-uuid&force=true failed: fetch failed (connect ECONNREFUSED 127.0.0.1:443)";

    await expect(
      coolifyApi({ baseUrl, token, fetch: failing }).deploy(applicationUuid),
    ).rejects.toThrow(expected);
  });

  // A proxy in front of Coolify can answer 200 with an HTML page.
  it("fails when the answer is not JSON", async () => {
    const status = 200;
    const { fetch } = fakeFetch(status, "<html>Maintenance</html>");
    const expected = {
      status,
      message:
        "POST https://coolify.example.com/api/v1/deploy?uuid=server-uuid&force=true answered 200 with invalid JSON: <html>Maintenance</html>",
    };

    await expect(
      coolifyApi({ baseUrl, token, fetch }).deploy(applicationUuid),
    ).rejects.toMatchObject(expected);
  });

  it("fails without a status when the connection drops while the answer is read", async () => {
    const dropping: typeof fetch = async () =>
      new Response(
        new ReadableStream({
          start: (controller) => controller.error(new Error("socket hang up")),
        }),
      );
    const expected = {
      status: null,
      message:
        "POST https://coolify.example.com/api/v1/deploy?uuid=server-uuid&force=true failed: socket hang up",
    };

    await expect(
      coolifyApi({ baseUrl, token, fetch: dropping }).deploy(applicationUuid),
    ).rejects.toMatchObject(expected);
  });

  // A request that hangs would otherwise outlive every timeout of the deploy.
  it("gives up on a request that gets no answer in time, without a status", async () => {
    const requestTimeoutMs = 1;
    const hanging: typeof fetch = (_input, init) =>
      new Promise((_resolve, reject) => {
        init?.signal?.addEventListener("abort", () => reject(init.signal?.reason));
      });
    const expected = { status: null };

    await expect(
      coolifyApi({ baseUrl, token, fetch: hanging, requestTimeoutMs }).deploy(applicationUuid),
    ).rejects.toMatchObject(expected);
  });

  it("reads an application's branch, watch paths and status", async () => {
    const answer = {
      uuid: applicationUuid,
      git_branch: "main",
      watch_paths: "apps/server/**\r\napi/openapi.json\n",
      status: "running:healthy",
    };
    const { fetch, calls } = fakeFetch(200, answer);
    const expected = {
      application: {
        gitBranch: "main",
        watchPaths: ["apps/server/**", "api/openapi.json"],
        status: "running:healthy",
      },
      calls: [
        {
          url: "https://coolify.example.com/api/v1/applications/server-uuid",
          method: "GET",
          authorization: "Bearer coolify-token",
        },
      ],
    };

    const application = await coolifyApi({ baseUrl, token, fetch }).application(applicationUuid);

    expect({ application, calls }).toEqual(expected);
  });

  it.each([
    {
      label: "its dashboard link",
      answer: {
        status: "in_progress",
        deployment_url: "/project/p/environment/e/application/a/deployment/d",
      },
      expected: {
        status: "in_progress",
        url: "https://coolify.example.com/project/p/environment/e/application/a/deployment/d",
      },
    },
    {
      label: "no link when Coolify gives none",
      answer: { status: "queued" },
      expected: { status: "queued", url: null },
    },
  ])("reads a deployment's status and $label", async ({ answer, expected }) => {
    const { fetch, calls } = fakeFetch(200, answer);
    const expectedUrl = "https://coolify.example.com/api/v1/deployments/deployment-uuid";

    const deployment = await coolifyApi({ baseUrl, token, fetch }).deployment(deploymentUuid);

    expect({ deployment, urls: calls.map((call) => call.url) }).toEqual({
      deployment: expected,
      urls: [expectedUrl],
    });
  });

  it("sends the tool's User-Agent to Coolify", async () => {
    const agents: (string | null)[] = [];
    const fetch: typeof globalThis.fetch = async (_input, init) => {
      agents.push(new Headers(init?.headers).get("user-agent"));
      return new Response(JSON.stringify({ status: "queued" }));
    };

    await coolifyApi({ baseUrl, token, fetch }).deployment(deploymentUuid);

    expect(agents).toEqual([USER_AGENT]);
  });
});
