import { describe, expect, it } from "vite-plus/test";

import type { Application, Coolify, Deployment } from "./coolify.ts";
import {
  deployService,
  UNCHECKED_RUNNING_WINDOW_MS,
  type DeployOptions,
} from "./deploy-service.ts";
import { HttpError } from "./http.ts";
import type { Service } from "./services.ts";

const server: Service = {
  name: "janus-server",
  coolifyUuid: "server-uuid",
  stage: 1,
  watchPaths: ["apps/server/**", "api/openapi.json"],
  healthChecked: true,
};

const deploymentUuid = "deployment-uuid";
const pollIntervalMs = 5_000;

const healthy: Application = {
  gitBranch: "main",
  watchPaths: ["apps/server/**", "api/openapi.json"],
  status: "running:healthy",
};
const finished: Deployment = { status: "finished", url: null };

// A Coolify whose application and deployment reads answer from scripts, one
// entry per call, the last one repeating; an Error entry is thrown. Its
// deploy fails with `deployError` when given. Every call is recorded.
function fakeCoolify({
  applications = [healthy],
  deployments = [finished],
  deployError = null,
}: {
  applications?: (Application | Error)[];
  deployments?: (Deployment | Error)[];
  deployError?: Error | null;
}): { coolify: Coolify; calls: string[] } {
  const calls: string[] = [];
  const next = <T>(script: (T | Error)[]): T => {
    const entry = script.length > 1 ? script.shift() : script[0];
    if (entry instanceof Error) {
      throw entry;
    }
    return entry as T;
  };
  const coolify: Coolify = {
    application: async (uuid) => {
      calls.push(`application ${uuid}`);
      return next(applications);
    },
    deploy: async (uuid) => {
      calls.push(`deploy ${uuid}`);
      if (deployError !== null) {
        throw deployError;
      }
      return deploymentUuid;
    },
    deployment: async (uuid) => {
      calls.push(`deployment ${uuid}`);
      return next(deployments);
    },
  };
  return { coolify, calls };
}

// Options with a fake clock that only moves when the code sleeps, and a log
// that keeps its lines.
function options(coolify: Coolify): { options: DeployOptions; lines: string[]; sleeps: number[] } {
  const lines: string[] = [];
  const sleeps: number[] = [];
  let time = 0;
  return {
    options: {
      coolify,
      branch: "main",
      log: {
        info: (message) => lines.push(message),
        warning: (message) => lines.push(`warning: ${message}`),
        error: (message) => lines.push(`error: ${message}`),
      },
      now: () => time,
      sleep: async (ms) => {
        sleeps.push(ms);
        time += ms;
      },
      pollIntervalMs,
      deploymentTimeoutMs: 25 * 60_000,
      healthTimeoutMs: 3 * 60_000,
    },
    lines,
    sleeps,
  };
}

describe("deployService", () => {
  it("deploys a service once its deployment finished and it reports healthy", async () => {
    const { coolify, calls } = fakeCoolify({});
    const expectedCalls = [
      "application server-uuid",
      "deploy server-uuid",
      "deployment deployment-uuid",
      "application server-uuid",
    ];

    const result = await deployService(server, options(coolify).options);

    expect({ result, calls }).toEqual({ result: { ok: true }, calls: expectedCalls });
  });

  it("refuses to deploy a resource that tracks another branch", async () => {
    const { coolify, calls } = fakeCoolify({
      applications: [{ ...healthy, gitBranch: "integration" }],
    });
    const expected = {
      result: {
        ok: false,
        error:
          "janus-server's Coolify resource tracks the branch integration, not main, so a deploy would ship integration. Set its branch to main.",
      },
      calls: ["application server-uuid"],
    };

    const result = await deployService(server, options(coolify).options);

    expect({ result, calls }).toEqual(expected);
  });

  // Documentation only: Coolify's own auto deploy, the one user of the
  // setting, is off.
  it("warns when the resource's watch paths differ from the service's, and deploys", async () => {
    const { coolify } = fakeCoolify({
      applications: [{ ...healthy, watchPaths: ["apps/server/**"] }],
    });
    const { options: deployOptions, lines } = options(coolify);
    const expectedWarning =
      "warning: janus-server's Coolify watch paths (apps/server/**) differ from tools/deploy's (apps/server/**, api/openapi.json). Set them to the output of: node tools/deploy/src/main.ts watch-paths janus-server";

    const result = await deployService(server, deployOptions);

    expect({ result, warnings: lines.filter((line) => line.startsWith("warning:")) }).toEqual({
      result: { ok: true },
      warnings: [expectedWarning],
    });
  });

  it("polls the deployment every interval while it is queued or in progress", async () => {
    const { coolify, calls } = fakeCoolify({
      deployments: [
        { status: "queued", url: null },
        { status: "in_progress", url: null },
        finished,
      ],
    });
    const { options: deployOptions, sleeps } = options(coolify);
    const expected = {
      result: { ok: true },
      polls: 3,
      sleeps: [pollIntervalMs, pollIntervalMs],
    };

    const result = await deployService(server, deployOptions);

    expect({
      result,
      polls: calls.filter((call) => call.startsWith("deployment ")).length,
      sleeps,
    }).toEqual(expected);
  });

  it.each(["failed", "cancelled-by-user", "skipped"])(
    "fails when the deployment ends as %s, without checking the application again",
    async (status) => {
      const { coolify, calls } = fakeCoolify({ deployments: [{ status, url: null }] });
      const expected = {
        result: {
          ok: false,
          error: `janus-server's Coolify deployment deployment-uuid ended as ${status}.`,
        },
        applicationReads: 1,
      };

      const result = await deployService(server, options(coolify).options);

      expect({
        result,
        applicationReads: calls.filter((call) => call.startsWith("application ")).length,
      }).toEqual(expected);
    },
  );

  it("fails when the deployment does not finish within its timeout", async () => {
    const { coolify } = fakeCoolify({ deployments: [{ status: "in_progress", url: null }] });
    const expected = {
      ok: false,
      error:
        "janus-server's Coolify deployment deployment-uuid did not finish within 25 minutes; its last status was in_progress.",
    };

    expect(await deployService(server, options(coolify).options)).toEqual(expected);
  });

  it("retries a poll that got no answer or a server error, with a warning", async () => {
    const unanswered = new HttpError("GET /deployments/deployment-uuid failed: fetch failed", null);
    const serverError = new HttpError(
      "GET /deployments/deployment-uuid answered 502: Bad Gateway",
      502,
    );
    const { coolify } = fakeCoolify({ deployments: [unanswered, serverError, finished] });
    const { options: deployOptions, lines } = options(coolify);
    const expected = {
      result: { ok: true },
      warnings: [
        "warning: Reading janus-server's Coolify deployment failed, retrying: GET /deployments/deployment-uuid failed: fetch failed",
        "warning: Reading janus-server's Coolify deployment failed, retrying: GET /deployments/deployment-uuid answered 502: Bad Gateway",
      ],
    };

    const result = await deployService(server, deployOptions);

    expect({ result, warnings: lines.filter((line) => line.startsWith("warning:")) }).toEqual(
      expected,
    );
  });

  it.each([401, 403, 404])(
    "fails at once when a deployment poll is answered %i",
    async (status) => {
      const refused = new HttpError(
        `GET /deployments/deployment-uuid answered ${status}: {}`,
        status,
      );
      const { coolify, calls } = fakeCoolify({ deployments: [refused, finished] });
      const expected = {
        result: {
          ok: false,
          error: `Deploying janus-server failed: GET /deployments/deployment-uuid answered ${status}: {}`,
        },
        polls: 1,
      };

      const result = await deployService(server, options(coolify).options);

      expect({
        result,
        polls: calls.filter((call) => call.startsWith("deployment ")).length,
      }).toEqual(expected);
    },
  );

  it.each([
    {
      label: "its dashboard link",
      url: "https://coolify.example.com/project/p/deployment/deployment-uuid",
      expected:
        "janus-server: deploying, see https://coolify.example.com/project/p/deployment/deployment-uuid",
    },
    {
      label: "its UUID without a link",
      url: null,
      expected: "janus-server: deploying as Coolify deployment deployment-uuid",
    },
  ])("names the deployment once by $label", async ({ url, expected }) => {
    const { coolify } = fakeCoolify({
      deployments: [
        { status: "in_progress", url },
        { status: "finished", url },
      ],
    });
    const { options: deployOptions, lines } = options(coolify);

    await deployService(server, deployOptions);

    expect(lines.filter((line) => line.startsWith("janus-server: deploying"))).toEqual([expected]);
  });

  // Coolify finishes a rolling update once the new container passes its
  // health check, but the application's status can lag behind.
  it("waits for a health-checked service to report running:healthy", async () => {
    const unhealthy = { ...healthy, status: "running:unhealthy" };
    const { coolify, calls } = fakeCoolify({ applications: [healthy, unhealthy, healthy] });
    const expected = { result: { ok: true }, applicationReads: 3 };

    const result = await deployService(server, options(coolify).options);

    expect({
      result,
      applicationReads: calls.filter((call) => call.startsWith("application ")).length,
    }).toEqual(expected);
  });

  // Without a health check, Coolify reports running:unknown for good. A
  // status that is not running before the first running one may be the old
  // container being replaced.
  it("waits through a stopped status before a service without a health check runs", async () => {
    const bot: Service = { ...server, name: "janus-bot", healthChecked: false };
    const exited = { ...healthy, status: "exited:unhealthy" };
    const running = { ...healthy, status: "running:unknown" };
    const { coolify, calls } = fakeCoolify({ applications: [healthy, exited, running] });
    const expected = {
      result: { ok: true },
      healthReads: 1 + UNCHECKED_RUNNING_WINDOW_MS / pollIntervalMs + 1,
    };

    const result = await deployService(bot, options(coolify).options);

    expect({
      result,
      healthReads: calls.filter((call) => call.startsWith("application ")).length - 1,
    }).toEqual(expected);
  });

  // Coolify refreshes an application's status from a periodic container
  // check, so the first read after the deploy can still describe the old
  // container; reads across the window describe the new one.
  it("waits for a service without a health check to keep running for the window", async () => {
    const bot: Service = { ...server, name: "janus-bot", healthChecked: false };
    const running = { ...healthy, status: "running:unknown" };
    const { coolify, calls } = fakeCoolify({ applications: [healthy, running] });
    const { options: deployOptions, sleeps } = options(coolify);
    const expected = {
      result: { ok: true },
      healthReads: UNCHECKED_RUNNING_WINDOW_MS / pollIntervalMs + 1,
      waited: UNCHECKED_RUNNING_WINDOW_MS,
    };

    const result = await deployService(bot, deployOptions);

    expect({
      result,
      healthReads: calls.filter((call) => call.startsWith("application ")).length - 1,
      waited: sleeps.reduce((total, ms) => total + ms, 0),
    }).toEqual(expected);
  });

  // The stale read said running, then the status caught up with a new
  // container that crashed.
  it("fails at once when a service without a health check stops running within the window", async () => {
    const bot: Service = { ...server, name: "janus-bot", healthChecked: false };
    const running = { ...healthy, status: "running:unknown" };
    const exited = { ...healthy, status: "exited:unhealthy" };
    const { coolify, calls } = fakeCoolify({ applications: [healthy, running, exited, running] });
    const expected = {
      result: {
        ok: false,
        error:
          "janus-bot stopped running within 2 minutes of first reporting running after its deploy; its status went to exited:unhealthy.",
      },
      healthReads: 2,
    };

    const result = await deployService(bot, options(coolify).options);

    expect({
      result,
      healthReads: calls.filter((call) => call.startsWith("application ")).length - 1,
    }).toEqual(expected);
  });

  it("fails a service without a health check whose window does not end within the health timeout", async () => {
    const bot: Service = { ...server, name: "janus-bot", healthChecked: false };
    const running = { ...healthy, status: "running:unknown" };
    const healthTimeoutMs = 60_000;
    const { coolify } = fakeCoolify({ applications: [healthy, running] });
    const expected = {
      ok: false,
      error:
        "janus-bot did not keep running for 2 minutes within 1 minute of its deploy; its last status was running:unknown.",
    };

    const result = await deployService(bot, { ...options(coolify).options, healthTimeoutMs });

    expect(result).toEqual(expected);
  });

  it("fails when the service does not report healthy within its timeout", async () => {
    const unhealthy = { ...healthy, status: "running:unhealthy" };
    const { coolify } = fakeCoolify({ applications: [healthy, unhealthy] });
    const expected = {
      ok: false,
      error:
        "janus-server did not report running:healthy within 3 minutes of its deploy; its last status was running:unhealthy.",
    };

    expect(await deployService(server, options(coolify).options)).toEqual(expected);
  });

  it("retries a health poll that got a server error, with a warning", async () => {
    const serverError = new HttpError(
      "GET /applications/server-uuid answered 503: Unavailable",
      503,
    );
    const { coolify } = fakeCoolify({ applications: [healthy, serverError, healthy] });
    const { options: deployOptions, lines } = options(coolify);
    const expected = {
      result: { ok: true },
      warnings: [
        "warning: Reading janus-server's Coolify application failed, retrying: GET /applications/server-uuid answered 503: Unavailable",
      ],
    };

    const result = await deployService(server, deployOptions);

    expect({ result, warnings: lines.filter((line) => line.startsWith("warning:")) }).toEqual(
      expected,
    );
  });

  // A Cloudflare 502 or a timeout before the branch check would otherwise
  // fail the service at once.
  it("retries the first read of the application that got a server error, with a warning", async () => {
    const serverError = new HttpError(
      "GET /applications/server-uuid answered 502: Bad Gateway",
      502,
    );
    const { coolify, calls } = fakeCoolify({ applications: [serverError, healthy] });
    const { options: deployOptions, lines } = options(coolify);
    const expected = {
      result: { ok: true },
      firstCalls: ["application server-uuid", "application server-uuid", "deploy server-uuid"],
      warnings: [
        "warning: Reading janus-server's Coolify application failed, retrying: GET /applications/server-uuid answered 502: Bad Gateway",
      ],
    };

    const result = await deployService(server, deployOptions);

    expect({
      result,
      firstCalls: calls.slice(0, 3),
      warnings: lines.filter((line) => line.startsWith("warning:")),
    }).toEqual(expected);
  });

  // A repeated POST could queue a second build of the service.
  it.each([
    {
      label: "a server error",
      deployError: new HttpError(
        "POST /deploy?uuid=server-uuid&force=true answered 502: Bad Gateway",
        502,
      ),
    },
    {
      label: "no answer",
      deployError: new HttpError(
        "POST /deploy?uuid=server-uuid&force=true failed: fetch failed",
        null,
      ),
    },
  ])("fails after one request to start the deploy that got $label", async ({ deployError }) => {
    const { coolify, calls } = fakeCoolify({ deployError });
    const expected = {
      result: { ok: false, error: `Deploying janus-server failed: ${deployError.message}` },
      deploys: ["deploy server-uuid"],
    };

    const result = await deployService(server, options(coolify).options);

    expect({ result, deploys: calls.filter((call) => call.startsWith("deploy ")) }).toEqual(
      expected,
    );
  });
});

describe("UNCHECKED_RUNNING_WINDOW_MS", () => {
  it("is 2 minutes, longer than Coolify's refresh of an application's status", () => {
    expect(UNCHECKED_RUNNING_WINDOW_MS).toBe(120_000);
  });
});
