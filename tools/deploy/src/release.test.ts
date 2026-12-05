import { describe, expect, it } from "vite-plus/test";

import type { DeployResult } from "./deploy-service.ts";
import type { DeploymentState, GitHub } from "./github.ts";
import { HttpError } from "./http.ts";
import type { Git } from "./plan.ts";
import { release, type ReleaseOptions } from "./release.ts";
import type { Service } from "./services.ts";

const server: Service = {
  name: "janus-server",
  coolifyUuid: "server-uuid",
  stage: 1,
  watchPaths: ["apps/server/**"],
  healthChecked: true,
};
const bot: Service = {
  name: "janus-bot",
  coolifyUuid: "bot-uuid",
  stage: 2,
  watchPaths: ["apps/bot/**"],
  healthChecked: false,
};
const web: Service = {
  name: "janus-web",
  coolifyUuid: "web-uuid",
  stage: 2,
  watchPaths: ["apps/web/**"],
  healthChecked: true,
};
const services = [server, bot, web];

// SHA-256 commit IDs: 64 hex characters.
const head = "a".repeat(64);
const logUrl = "https://github.example/owner/janus/actions/runs/42";
const retryIntervalMs = 5_000;

// Every recorded commit is an ancestor of head, and nothing changed since:
// a service deploys only when it has no record.
const git: Git = {
  commitExists: async () => true,
  isAncestor: async (ancestor, descendant) => descendant === head || ancestor === descendant,
  changedFiles: async () => [],
};

// A GitHub whose records say which services were deployed at head, whose
// main points at the commits of `mainShas` (one per read, the last one
// repeating; an Error entry is thrown), whose new deployments resolve main
// to `createdSha` (or, for a task of `createdShas`, to its commit), and
// that keeps every write, or refuses the creation of a
// deployment with `writeError` and its statuses with `statusError` (only
// those of `refusedStates` when given). `readError` makes every record read
// fail.
function fakeGitHub({
  deployedAtHead = [] as Service[],
  mainShas = [head],
  createdSha = head,
  createdShas = {} as Record<string, string>,
  writeError = null as Error | null,
  statusError = null as Error | null,
  refusedStates = null as DeploymentState[] | null,
  readError = null as Error | null,
}: {
  deployedAtHead?: Service[];
  mainShas?: (string | Error)[];
  createdSha?: string;
  createdShas?: Record<string, string>;
  writeError?: Error | null;
  statusError?: Error | null;
  refusedStates?: DeploymentState[] | null;
  readError?: Error | null;
}): { github: GitHub; writes: string[] } {
  const writes: string[] = [];
  let nextId = 1;
  const github: GitHub = {
    lastDeployedSha: async (task) => {
      if (readError !== null) {
        throw readError;
      }
      return deployedAtHead.some((service) => task === `deploy:${service.name}`) ? head : null;
    },
    createDeployment: async ({ ref, task }) => {
      if (writeError !== null) {
        throw writeError;
      }
      const id = nextId++;
      writes.push(`create ${id} ${task} ${ref}`);
      return { id, sha: createdShas[task] ?? createdSha };
    },
    setDeploymentStatus: async (
      id: number,
      state: DeploymentState,
      url: string,
      description?: string,
    ) => {
      if (statusError !== null && (refusedStates?.includes(state) ?? true)) {
        throw statusError;
      }
      writes.push([`status ${id} ${state} ${url}`, description].filter(Boolean).join(" "));
    },
    branchSha: async () => {
      const answer = (mainShas.length > 1 ? mainShas.shift() : mainShas[0]) ?? head;
      if (answer instanceof Error) {
        throw answer;
      }
      return answer;
    },
  };
  return { github, writes };
}

// Options whose deploys succeed unless the service is in `failing`, with a
// fake clock that only moves when the code sleeps, and that keep the order
// deploys start and end in, the log lines and the summary.
function releaseOptions(
  github: GitHub,
  { failing = [] as Service[] }: { failing?: Service[] } = {},
): { options: ReleaseOptions; events: string[]; lines: string[]; summaries: string[] } {
  const events: string[] = [];
  const lines: string[] = [];
  const summaries: string[] = [];
  let time = 0;
  const deploy = async (service: Service): Promise<DeployResult> => {
    events.push(`start ${service.name}`);
    await Promise.resolve();
    events.push(`end ${service.name}`);
    return failing.includes(service) ? { ok: false, error: `${service.name} broke` } : { ok: true };
  };
  return {
    options: {
      services,
      head,
      branch: "main",
      git,
      github,
      deploy,
      logUrl,
      log: {
        info: (message) => lines.push(message),
        warning: (message) => lines.push(`warning: ${message}`),
        error: (message) => lines.push(`error: ${message}`),
      },
      writeSummary: async (markdown) => {
        summaries.push(markdown);
      },
      now: () => time,
      sleep: async (ms) => {
        time += ms;
      },
      retryIntervalMs,
    },
    events,
    lines,
    summaries,
  };
}

describe("release", () => {
  it("deploys nothing and succeeds when every service is deployed already", async () => {
    const { github } = fakeGitHub({ deployedAtHead: services });
    const { options, events } = releaseOptions(github);

    const exitCode = await release(options);

    expect({ exitCode, events }).toEqual({ exitCode: 0, events: [] });
  });

  it("deploys the server alone first, then the bot and the web app side by side", async () => {
    const { github } = fakeGitHub({});
    const { options, events } = releaseOptions(github);
    const expected = {
      exitCode: 0,
      events: [
        "start janus-server",
        "end janus-server",
        "start janus-bot",
        "start janus-web",
        "end janus-bot",
        "end janus-web",
      ],
    };

    const exitCode = await release(options);

    expect({ exitCode, events }).toEqual(expected);
  });

  it("stops after a failed server deploy and skips the later stage", async () => {
    const { github } = fakeGitHub({});
    const { options, events, lines } = releaseOptions(github, { failing: [server] });
    const expected = {
      exitCode: 1,
      events: ["start janus-server", "end janus-server"],
      errors: ["error: janus-server broke"],
      skipped: ["Skipped stage 2 (janus-bot, janus-web) because stage 1 failed."],
    };

    const exitCode = await release(options);

    expect({
      exitCode,
      events,
      errors: lines.filter((line) => line.startsWith("error:")),
      skipped: lines.filter((line) => line.startsWith("Skipped")),
    }).toEqual(expected);
  });

  // Coolify deploys the tip of main, so after a newer push it would ship
  // commits whose CI has not passed; that push's own run deploys them.
  it("stops, successfully, when main moved on before a stage", async () => {
    const newer = "b".repeat(64);
    // Main is read before stage 1, after the server's deploy, then before
    // stage 2.
    const { github } = fakeGitHub({ mainShas: [head, head, newer] });
    const { options, events, lines } = releaseOptions(github);
    const expected = {
      exitCode: 0,
      events: ["start janus-server", "end janus-server"],
      warnings: [
        "warning: main moved on to bbbbbbbbbbbb before stage 2 (janus-bot, janus-web), so a deploy would ship commits whose checks have not passed. The run of the newer push deploys them.",
      ],
    };

    const exitCode = await release(options);

    expect({
      exitCode,
      events,
      warnings: lines.filter((line) => line.startsWith("warning:")),
    }).toEqual(expected);
  });

  // A proxy's 502 before a stage would otherwise end the release.
  it("retries a read of main before a stage that got a server error, with a warning", async () => {
    const serverError = new HttpError("GET /git/ref/heads/main answered 502: Bad Gateway", 502);
    const { github } = fakeGitHub({ deployedAtHead: [bot, web], mainShas: [serverError, head] });
    const { options, events, lines } = releaseOptions(github);
    const expected = {
      exitCode: 0,
      events: ["start janus-server", "end janus-server"],
      warnings: [
        "warning: Reading main on GitHub failed, retrying: GET /git/ref/heads/main answered 502: Bad Gateway",
      ],
    };

    const exitCode = await release(options);

    expect({
      exitCode,
      events,
      warnings: lines.filter((line) => line.startsWith("warning:")),
    }).toEqual(expected);
  });

  // An outage longer than the retries: the release cannot tell whether main
  // moved on, so it deploys nothing more.
  it("fails, deploying nothing more, when main cannot be read before a stage", async () => {
    const serverError = new HttpError("GET /git/ref/heads/main answered 502: Bad Gateway", 502);
    const { github } = fakeGitHub({ mainShas: [serverError] });
    const { options, events, lines } = releaseOptions(github);
    const expected = {
      exitCode: 1,
      events: [],
      errors: [
        "error: Could not read main on GitHub before stage 1 (janus-server), so it was not deployed: GET /git/ref/heads/main answered 502: Bad Gateway",
      ],
      skipped: ["Skipped stage 2 (janus-bot, janus-web) because main could not be read."],
    };

    const exitCode = await release(options);

    expect({
      exitCode,
      events,
      errors: lines.filter((line) => line.startsWith("error:")),
      skipped: lines.filter((line) => line.startsWith("Skipped")),
    }).toEqual(expected);
  });

  it("deploys and records nothing when main moved on before the first stage", async () => {
    const newer = "b".repeat(64);
    const { github, writes } = fakeGitHub({ mainShas: [newer] });
    const { options, events, lines } = releaseOptions(github);
    const expected = {
      exitCode: 0,
      events: [],
      writes: [],
      warnings: [
        "warning: main moved on to bbbbbbbbbbbb before stage 1 (janus-server), so a deploy would ship commits whose checks have not passed. The run of the newer push deploys them.",
      ],
    };

    const exitCode = await release(options);

    expect({
      exitCode,
      events,
      writes,
      warnings: lines.filter((line) => line.startsWith("warning:")),
    }).toEqual(expected);
  });

  // Coolify clones main when the queued deployment starts, which can be
  // after the check before the stage: it may have shipped the newer commit.
  it("records a service as not deployed when main moved on during its deploy", async () => {
    const newer = "b".repeat(64);
    const { github, writes } = fakeGitHub({ deployedAtHead: [bot, web], mainShas: [head, newer] });
    const { options, lines } = releaseOptions(github);
    const expected = {
      exitCode: 0,
      writes: [
        "create 1 deploy:janus-server main",
        `status 1 in_progress ${logUrl}`,
        `status 1 error ${logUrl} main moved on to bbbbbbbbbbbb during the deploy, so it may have shipped unchecked commits`,
      ],
      warnings: [
        "warning: main moved on to bbbbbbbbbbbb while janus-server deployed, so Coolify may have shipped commits whose checks have not passed. Its record says it was not deployed, and the run of the newer push deploys it again.",
      ],
    };

    const exitCode = await release(options);

    expect({
      exitCode,
      writes,
      warnings: lines.filter((line) => line.startsWith("warning:")),
    }).toEqual(expected);
  });

  // A GitHub outage right after the deploy: the release cannot tell what
  // Coolify shipped, and the other services of the stage still need their
  // records.
  it("records a service as not deployed when main cannot be read after its deploy", async () => {
    const unreadable = new Error("GET /git/ref/heads/main answered 502: Bad Gateway");
    const { github, writes } = fakeGitHub({
      deployedAtHead: [server],
      mainShas: [head, unreadable, head],
    });
    const { options, lines } = releaseOptions(github);
    const expected = {
      exitCode: 0,
      outcomes: [
        `status 1 error ${logUrl} could not read main after the deploy, so it may have shipped unchecked commits`,
        `status 2 success ${logUrl}`,
      ],
      warnings: [
        "warning: Could not read main after janus-bot deployed, so Coolify may have shipped commits whose checks have not passed. Its record says it was not deployed, and the next release deploys it again: GET /git/ref/heads/main answered 502: Bad Gateway",
      ],
    };

    const exitCode = await release(options);

    expect({
      exitCode,
      outcomes: writes.filter((write) => / (success|failure|error) /.test(write)).toSorted(),
      warnings: lines.filter((line) => line.startsWith("warning:")),
    }).toEqual(expected);
  });

  // The one green outcome where production may run a commit whose checks
  // have not passed, and a warning alone is easy to miss in a green run.
  it.each([
    {
      label: "main moved on during its deploy",
      mainShas: [head, "b".repeat(64)],
      expectedLine:
        "- **janus-server**: main moved on to bbbbbbbbbbbb during its deploy, so production may run that commit, whose checks have not passed; the run of the newer push deploys it again.",
    },
    {
      label: "main could not be read after its deploy",
      mainShas: [head, new Error("GET /git/ref/heads/main answered 502: Bad Gateway")],
      expectedLine:
        "- **janus-server**: main could not be read after its deploy, so production may run a newer commit whose checks have not passed; the next release deploys it again.",
    },
  ])(
    "lists a deploy recorded as an error because $label in the job summary",
    async ({ mainShas, expectedLine }) => {
      const { github } = fakeGitHub({ deployedAtHead: [bot, web], mainShas });
      const { options, summaries } = releaseOptions(github);

      await release(options);

      expect(summaries.join("").split("\n")).toContain(expectedLine);
    },
  );

  // An environment limited to the main branch refuses a deployment whose
  // ref is a bare commit.
  it("records a service's deployment on GitHub as in progress, then as its outcome", async () => {
    const { github, writes } = fakeGitHub({ deployedAtHead: [bot, web] });
    const { options } = releaseOptions(github);
    const expected = [
      "create 1 deploy:janus-server main",
      `status 1 in_progress ${logUrl}`,
      `status 1 success ${logUrl}`,
    ];

    await release(options);

    expect(writes).toEqual(expected);
  });

  it("fails when one service of a stage fails, and records each one's outcome", async () => {
    const { github, writes } = fakeGitHub({ deployedAtHead: [server] });
    const { options, events } = releaseOptions(github, { failing: [web] });
    const expected = {
      exitCode: 1,
      ended: ["end janus-bot", "end janus-web"],
      outcomes: [`status 1 success ${logUrl}`, `status 2 failure ${logUrl}`],
    };

    const exitCode = await release(options);

    expect({
      exitCode,
      ended: events.filter((event) => event.startsWith("end")),
      outcomes: writes.filter((write) => / (success|failure) /.test(write)).toSorted(),
    }).toEqual(expected);
  });

  it("deploys even when GitHub refuses to record the deployment, with a warning", async () => {
    const refused = new Error("POST /deployments answered 403: Resource not accessible");
    const { github } = fakeGitHub({ deployedAtHead: [bot, web], writeError: refused });
    const { options, events, lines } = releaseOptions(github);
    const expected = {
      exitCode: 0,
      events: ["start janus-server", "end janus-server"],
      warnings: [
        "warning: Could not record janus-server's deployment on GitHub, so its record lags and the next release deploys it again: POST /deployments answered 403: Resource not accessible",
      ],
    };

    const exitCode = await release(options);

    expect({
      exitCode,
      events,
      warnings: lines.filter((line) => line.startsWith("warning:")),
    }).toEqual(expected);
  });

  // Main moved on between the check before the stage and the creation:
  // Coolify, which clones main later, would ship commits whose checks have
  // not passed. The newer push's run deploys them.
  it("stops, successfully, without deploying, when GitHub created a deployment for another commit", async () => {
    const newer = "b".repeat(64);
    const { github, writes } = fakeGitHub({ createdSha: newer });
    const { options, events, lines, summaries } = releaseOptions(github);
    const expected = {
      exitCode: 0,
      events: [],
      writes: [
        "create 1 deploy:janus-server main",
        `status 1 error ${logUrl} created for bbbbbbbbbbbb, not the released aaaaaaaaaaaa: main moved on, so it was not deployed`,
      ],
      warnings: [
        "warning: main moved on to bbbbbbbbbbbb before janus-server deployed (GitHub created its deployment for that commit), so a deploy would ship commits whose checks have not passed. The run of the newer push deploys it.",
      ],
      skipped: ["Skipped stage 2 (janus-bot, janus-web) because main moved on."],
      serviceLines: [
        "- **janus-server**: not deployed, since main moved on to bbbbbbbbbbbb before its deploy started; the run of the newer push deploys it.",
      ],
    };

    const exitCode = await release(options);

    expect({
      exitCode,
      events,
      writes,
      warnings: lines.filter((line) => line.startsWith("warning:")),
      skipped: lines.filter((line) => line.startsWith("Skipped")),
      serviceLines: summaries
        .join("")
        .split("\n")
        .filter((line) => line.startsWith("- **")),
    }).toEqual(expected);
  });

  // The web app's deployment proves main moved on before the bot's deploy
  // was triggered, so Coolify would clone the newer commit for the bot too.
  it("deploys neither service of a stage once GitHub created one's deployment for another commit", async () => {
    const newer = "b".repeat(64);
    const { github, writes } = fakeGitHub({
      deployedAtHead: [server],
      createdShas: { "deploy:janus-web": newer },
    });
    const { options, events, lines } = releaseOptions(github);
    const expected = {
      exitCode: 0,
      events: [],
      outcomes: [
        `status 1 error ${logUrl} not deployed: main moved on to bbbbbbbbbbbb before the deploy started`,
        `status 2 error ${logUrl} created for bbbbbbbbbbbb, not the released aaaaaaaaaaaa: main moved on, so it was not deployed`,
      ],
      warnings: [
        "warning: main moved on to bbbbbbbbbbbb before janus-web deployed (GitHub created its deployment for that commit), so a deploy would ship commits whose checks have not passed. The run of the newer push deploys it.",
        "warning: main moved on to bbbbbbbbbbbb before janus-bot deployed, so a deploy would ship commits whose checks have not passed. The run of the newer push deploys it.",
      ],
    };

    const exitCode = await release(options);

    expect({
      exitCode,
      events,
      outcomes: writes.filter((write) => / (success|failure|error) /.test(write)).toSorted(),
      warnings: lines.filter((line) => line.startsWith("warning:")),
    }).toEqual(expected);
  });

  // A warning alone is easy to miss in a green run, and a record that is
  // never written redeploys the service on every release.
  it.each([
    {
      label: "GitHub refused to create it",
      failure: {
        writeError: new HttpError(
          "POST /deployments answered 422: not allowed to deploy to production",
          422,
        ),
      },
      cause: "GitHub answered 422",
    },
    {
      label: "GitHub did not answer its creation",
      failure: { writeError: new HttpError("POST /deployments failed: fetch failed", null) },
      cause: "GitHub did not answer",
    },
    {
      label: "GitHub refused its status",
      failure: {
        statusError: new HttpError(
          "POST /deployments/1/statuses answered 403: Resource not accessible",
          403,
        ),
      },
      cause: "GitHub answered 403",
    },
  ])(
    "lists a record that was not written ($label) in the job summary",
    async ({ failure, cause }) => {
      const { github } = fakeGitHub({ deployedAtHead: [bot, web], ...failure });
      const { options, summaries } = releaseOptions(github);
      const expectedLine = `- **janus-server**: its deployment record was not written (${cause}), so the next release deploys it again.`;

      await release(options);

      expect(summaries.join("").split("\n")).toContain(expectedLine);
    },
  );

  it("deploys even when GitHub refuses a deployment's status, with a warning", async () => {
    const refused = new Error("POST /deployments/1/statuses answered 403: Resource not accessible");
    const { github } = fakeGitHub({ deployedAtHead: [bot, web], statusError: refused });
    const { options, events, lines } = releaseOptions(github);
    const expected = {
      exitCode: 0,
      events: ["start janus-server", "end janus-server"],
      warnings: [
        "warning: Could not mark janus-server's deployment as in progress on GitHub; its outcome is recorded after the deploy: POST /deployments/1/statuses answered 403: Resource not accessible",
        "warning: Could not record janus-server's deployment on GitHub, so its record lags and the next release deploys it again: POST /deployments/1/statuses answered 403: Resource not accessible",
      ],
    };

    const exitCode = await release(options);

    expect({
      exitCode,
      events,
      warnings: lines.filter((line) => line.startsWith("warning:")),
    }).toEqual(expected);
  });

  // One request that timed out: the outcome written after the deploy is
  // the record, so it does not lag.
  it("only warns when GitHub refuses the in progress status but records the outcome", async () => {
    const refused = new HttpError("POST /deployments/1/statuses failed: fetch failed", null);
    const { github, writes } = fakeGitHub({
      deployedAtHead: [bot, web],
      statusError: refused,
      refusedStates: ["in_progress"],
    });
    const { options, lines, summaries } = releaseOptions(github);
    const expected = {
      writes: ["create 1 deploy:janus-server main", `status 1 success ${logUrl}`],
      warnings: [
        "warning: Could not mark janus-server's deployment as in progress on GitHub; its outcome is recorded after the deploy: POST /deployments/1/statuses failed: fetch failed",
      ],
      serviceLines: [],
    };

    await release(options);

    expect({
      writes,
      warnings: lines.filter((line) => line.startsWith("warning:")),
      serviceLines: summaries.filter((summary) => summary.includes("**janus-server**")),
    }).toEqual(expected);
  });

  it("lists a record that was not written once when GitHub refuses every status", async () => {
    const refused = new HttpError(
      "POST /deployments/1/statuses answered 403: Resource not accessible",
      403,
    );
    const { github } = fakeGitHub({ deployedAtHead: [bot, web], statusError: refused });
    const { options, summaries } = releaseOptions(github);
    const expectedLines = [
      "- **janus-server**: its deployment record was not written (GitHub answered 403), so the next release deploys it again.",
    ];

    await release(options);

    expect(
      summaries
        .join("")
        .split("\n")
        .filter((line) => line.includes("**janus-server**")),
    ).toEqual(expectedLines);
  });

  it("fails before deploying anything when the records cannot be read", async () => {
    const unreadable = new Error("GET /deployments answered 401: Bad credentials");
    const { github } = fakeGitHub({ readError: unreadable });
    const { options, events, lines } = releaseOptions(github);
    const expected = {
      exitCode: 1,
      events: [],
      errors: [
        "error: Could not read the deployment records on GitHub, so nothing was deployed: GET /deployments answered 401: Bad credentials",
      ],
    };

    const exitCode = await release(options);

    expect({ exitCode, events, errors: lines.filter((line) => line.startsWith("error:")) }).toEqual(
      expected,
    );
  });

  it("adds the plan to the job summary", async () => {
    const { github } = fakeGitHub({ deployedAtHead: [bot, web] });
    const { options, summaries } = releaseOptions(github);
    const expectedRow = "| janus-server | 1 | deploy | no previous deploy recorded |";

    await release(options);

    expect(summaries.join("")).toContain(expectedRow);
  });
});
