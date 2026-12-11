import { execFileSync } from "node:child_process";
import { mkdtempSync, mkdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";

import { afterEach, beforeEach, describe, expect, it } from "vite-plus/test";

import { requiredEnv, run, USAGE, type Io } from "./main.ts";
import { SERVICES, watchPathsText } from "./services.ts";

// A git hook runs these tests with git's repository variables set, such as
// GIT_DIR, which is absolute in a linked worktree: the code under test would
// then run git in the repository the hook belongs to, not in the test's own.
// They are cleared for each test, as git clears them when it enters another
// repository, and put back after it.
const localGitVariables = execFileSync("git", ["rev-parse", "--local-env-vars"], {
  encoding: "utf8",
})
  .split("\n")
  .filter((name) => name !== "");
let savedGitVariables: Map<string, string | undefined>;

beforeEach(() => {
  savedGitVariables = new Map(localGitVariables.map((name) => [name, process.env[name]]));
  for (const name of localGitVariables) {
    delete process.env[name];
  }
});

afterEach(() => {
  for (const [name, value] of savedGitVariables) {
    if (value === undefined) {
      delete process.env[name];
    } else {
      process.env[name] = value;
    }
  }
});

// An Io that keeps what the command prints and fails any request or sleep
// a test did not expect.
function io(env: Record<string, string> = {}): { io: Io; out: string[] } {
  const out: string[] = [];
  return {
    io: {
      env,
      cwd: "/repository",
      out: (line) => out.push(line),
      fetch: async () => {
        throw new Error("unexpected request");
      },
      now: () => 0,
      sleep: async () => {
        throw new Error("unexpected sleep");
      },
    },
    out,
  };
}

describe("requiredEnv", () => {
  it("names every missing or empty variable, and never a value", () => {
    const secret = "secret-value";
    const env = { COOLIFY_TOKEN: secret, GITHUB_TOKEN: "", GITHUB_SHA: "abc" };
    const expected = "Missing environment variables: GITHUB_TOKEN, GITHUB_REPOSITORY.";
    const check = (): unknown =>
      requiredEnv(env, ["COOLIFY_TOKEN", "GITHUB_TOKEN", "GITHUB_REPOSITORY", "GITHUB_SHA"]);

    // The whole message, not a part of it, so nothing can follow it.
    expect(check).toThrow(new Error(expected));
    expect(check).not.toThrow(secret);
  });
});

describe("run", () => {
  it("prints a service's watch paths one per line", async () => {
    const { io: cli, out } = io();
    const expected = { exitCode: 0, out: ["apps/server/**\napi/openapi.json"] };

    const exitCode = await run(["watch-paths", "janus-server"], cli);

    expect({ exitCode, out }).toEqual(expected);
  });

  it.each([
    {
      label: "an unknown command",
      argv: ["rollback"],
      error: "::error::Unknown command: rollback",
    },
    { label: "no command", argv: [], error: "::error::No command given." },
    {
      label: "a mistyped option",
      argv: ["deploy-service", "janus-web", "--brnach", "integration"],
      error: `::error::Unknown option '--brnach'. To specify a positional argument starting with a '-', place it at the end of the command after '--', as in '-- "--brnach"`,
    },
    // What a failed `$(git merge-base ...)` inside the argument gives.
    {
      label: "an empty base",
      argv: ["plan", "--base", ""],
      error: "::error::--base takes a commit, not an empty value.",
    },
    {
      label: "a base without its value",
      argv: ["plan", "--base"],
      error: "::error::Option '--base <value>' argument missing",
    },
    {
      label: "deploy-service without a service",
      argv: ["deploy-service"],
      error: "::error::deploy-service takes one service name.",
    },
    {
      label: "deploy-service with two services",
      argv: ["deploy-service", "janus-server", "janus-web"],
      error: "::error::deploy-service takes one service name.",
    },
    {
      label: "an unknown service to deploy",
      argv: ["deploy-service", "janus-worker"],
      error:
        "::error::Unknown service janus-worker. Known services: janus-server, janus-bot, janus-web.",
    },
    {
      label: "an unknown service's watch paths",
      argv: ["watch-paths", "janus-worker"],
      error:
        "::error::Unknown service janus-worker. Known services: janus-server, janus-bot, janus-web.",
    },
  ])("prints the usage and exits with 2 for $label", async ({ argv, error }) => {
    const { io: cli, out } = io();
    const expected = { exitCode: 2, out: [error, USAGE] };

    const exitCode = await run(argv, cli);

    expect({ exitCode, out }).toEqual(expected);
  });

  it("deploys one service through Coolify on the branch given", async () => {
    const answers: Record<string, unknown> = {
      "GET https://coolify.driky.lol/api/v1/applications/sqy3fmtalnscys20xexklprd": {
        git_branch: "integration",
        watch_paths: "apps/server/**\napi/openapi.json",
        status: "running:healthy",
      },
      "POST https://coolify.driky.lol/api/v1/deploy?uuid=sqy3fmtalnscys20xexklprd&force=true": {
        deployments: [{ deployment_uuid: "deployment-uuid" }],
      },
      "GET https://coolify.driky.lol/api/v1/deployments/deployment-uuid": { status: "finished" },
    };
    const requests: string[] = [];
    const { io: cli } = io({ COOLIFY_TOKEN: "coolify-token" });
    const coolify: typeof fetch = async (input, init) => {
      const request = `${init?.method ?? "GET"} ${input instanceof Request ? input.url : input.toString()}`;
      requests.push(request);
      return new Response(JSON.stringify(answers[request]), {
        status: request in answers ? 200 : 404,
      });
    };
    const expected = {
      exitCode: 0,
      requests: [
        "GET https://coolify.driky.lol/api/v1/applications/sqy3fmtalnscys20xexklprd",
        "POST https://coolify.driky.lol/api/v1/deploy?uuid=sqy3fmtalnscys20xexklprd&force=true",
        "GET https://coolify.driky.lol/api/v1/deployments/deployment-uuid",
        "GET https://coolify.driky.lol/api/v1/applications/sqy3fmtalnscys20xexklprd",
      ],
    };

    const exitCode = await run(["deploy-service", "janus-server", "--branch", "integration"], {
      ...cli,
      fetch: coolify,
    });

    expect({ exitCode, requests }).toEqual(expected);
  });

  // Long enough for a service without a health check to keep running for
  // its window after a slow start.
  it("waits 5 minutes by default for the service to run healthy", async () => {
    const answers: Record<string, unknown> = {
      "GET https://coolify.driky.lol/api/v1/applications/sqy3fmtalnscys20xexklprd": {
        git_branch: "main",
        watch_paths: "apps/server/**\napi/openapi.json",
        status: "running:unhealthy",
      },
      "POST https://coolify.driky.lol/api/v1/deploy?uuid=sqy3fmtalnscys20xexklprd&force=true": {
        deployments: [{ deployment_uuid: "deployment-uuid" }],
      },
      "GET https://coolify.driky.lol/api/v1/deployments/deployment-uuid": { status: "finished" },
    };
    const coolify: typeof fetch = async (input, init) => {
      const request = `${init?.method ?? "GET"} ${input instanceof Request ? input.url : input.toString()}`;
      return new Response(JSON.stringify(answers[request]));
    };
    let time = 0;
    const clock = {
      now: () => time,
      sleep: async (ms: number) => {
        time += ms;
      },
    };
    const { io: cli, out } = io({ COOLIFY_TOKEN: "coolify-token" });
    const expectedError =
      "::error::janus-server did not report running:healthy within 5 minutes of its deploy; its last status was running:unhealthy.";

    const exitCode = await run(["deploy-service", "janus-server"], {
      ...cli,
      ...clock,
      fetch: coolify,
    });

    expect({ exitCode, errors: out.filter((line) => line.startsWith("::error::")) }).toEqual({
      exitCode: 1,
      errors: [expectedError],
    });
  });

  // A command line the tool cannot read, not a failed deploy.
  it.each(["0", "-5", "soon"])("refuses a poll interval of %s with the usage", async (interval) => {
    const { io: cli, out } = io({ COOLIFY_TOKEN: "coolify-token" });
    const expected = {
      exitCode: 2,
      out: [`::error::--poll-interval takes a positive number, not ${interval}.`, USAGE],
    };

    const exitCode = await run(
      ["deploy-service", "janus-server", `--poll-interval=${interval}`],
      cli,
    );

    expect({ exitCode, out }).toEqual(expected);
  });
});

describe("run plan", () => {
  // A throwaway SHA-256 repository with a base commit and a head commit
  // that changes one file of the web app.
  let repository: string;
  let base: string;
  let head: string;
  const gitEnv = Object.fromEntries(
    Object.entries(process.env).filter(([name]) => !name.startsWith("GIT_")),
  );
  const git = (...args: string[]): string =>
    execFileSync("git", ["-c", "user.name=Test", "-c", "user.email=test@example.com", ...args], {
      cwd: repository,
      env: gitEnv,
      encoding: "utf8",
    }).trim();
  const commitFile = (path: string, content: string): string => {
    mkdirSync(dirname(join(repository, path)), { recursive: true });
    writeFileSync(join(repository, path), content);
    git("add", "--all");
    git("commit", "--quiet", "--message", path);
    return git("rev-parse", "HEAD");
  };

  beforeEach(() => {
    repository = mkdtempSync(join(tmpdir(), "deploy-main-"));
    git("init", "--quiet", "--object-format=sha256", "--initial-branch=main");
    base = commitFile("README.md", "Janus\n");
    head = commitFile("apps/web/src/app.html", "<html></html>\n");
  });

  afterEach(() => {
    rmSync(repository, { recursive: true, force: true });
  });

  it("prints what a release of HEAD would deploy, diffing against the base given", async () => {
    const { io: cli, out } = io();
    const since = base.slice(0, 12);
    const expected = {
      exitCode: 0,
      out: [
        [
          `Deploy plan for ${head.slice(0, 12)}:`,
          `  janus-server  skip    unchanged since ${since}`,
          `  janus-bot     skip    unchanged since ${since}`,
          `  janus-web     deploy  1 changed file since ${since} matches its paths: apps/web/src/app.html`,
          "Stage 2: janus-web",
        ].join("\n"),
      ],
    };

    const exitCode = await run(["plan", "--base", base], { ...cli, cwd: repository });

    expect({ exitCode, out }).toEqual(expected);
  });

  it("diffs against each service's last recorded deploy when no base is given", async () => {
    const { io: cli, out } = io({ GITHUB_TOKEN: "github-token", GITHUB_REPOSITORY: "owner/janus" });
    const requests: string[] = [];
    // Every service was last deployed from `base`.
    const github: typeof fetch = async (input) => {
      const url = input instanceof Request ? input.url : input.toString();
      requests.push(url);
      const answer = url.includes("/statuses") ? [{ state: "success" }] : [{ id: 1, sha: base }];
      return new Response(JSON.stringify(answer));
    };
    const expectedFirstRequest =
      "https://api.github.com/repos/owner/janus/deployments?environment=production&task=deploy%3Ajanus-server&per_page=100";
    const expectedDecision = `  janus-web     deploy  1 changed file since ${base.slice(0, 12)} matches its paths: apps/web/src/app.html`;

    const exitCode = await run(["plan"], { ...cli, cwd: repository, fetch: github });

    expect({ exitCode, firstRequest: requests[0], decisions: out.join("\n").split("\n") }).toEqual({
      exitCode: 0,
      firstRequest: expectedFirstRequest,
      decisions: expect.arrayContaining([expectedDecision]),
    });
  });

  it("appends the plan to the job summary when GitHub Actions gives one", async () => {
    const summary = join(repository, "summary.md");
    writeFileSync(summary, "Earlier step\n");
    const { io: cli } = io({ GITHUB_STEP_SUMMARY: summary });
    const expectedRow = `| janus-web | 2 | deploy | 1 changed file since ${base.slice(0, 12)} matches its paths: apps/web/src/app.html |`;

    await run(["plan", "--base", base], { ...cli, cwd: repository });

    expect(readFileSync(summary, "utf8")).toMatch(
      new RegExp(`^Earlier step\n[^]*${RegExp.escape(expectedRow)}`),
    );
  });
});

describe("run release", () => {
  // The Io's fetch fails any request, so an exit before the first one shows
  // the check ran first.
  it("stops before any request when a variable is missing, naming it", async () => {
    const env = {
      COOLIFY_TOKEN: "coolify-token",
      GITHUB_TOKEN: "github-token",
      GITHUB_REPOSITORY: "owner/janus",
      GITHUB_SHA: "a".repeat(64),
      GITHUB_SERVER_URL: "https://github.com",
    };
    const { io: cli, out } = io(env);
    const expected = {
      exitCode: 1,
      out: ["::error::Missing environment variables: GITHUB_RUN_ID."],
    };

    const exitCode = await run(["release"], cli);

    expect({ exitCode, out }).toEqual(expected);
  });

  it("deploys every service without a record and records each deploy against the run", async () => {
    const head = "a".repeat(64);
    const env = {
      COOLIFY_TOKEN: "coolify-token",
      GITHUB_TOKEN: "github-token",
      GITHUB_REPOSITORY: "owner/janus",
      GITHUB_SHA: head,
      GITHUB_SERVER_URL: "https://github.com",
      GITHUB_RUN_ID: "42",
    };
    const posts: string[] = [];
    // GitHub has no records and main points at head; Coolify tracks main
    // with the table's watch paths, and every deploy finishes healthy.
    const services: typeof fetch = async (input, init) => {
      const url = input instanceof Request ? input.url : input.toString();
      const method = init?.method ?? "GET";
      const json = (answer: unknown): Response => new Response(JSON.stringify(answer));
      if (method === "POST") {
        posts.push(`${url} ${typeof init?.body === "string" ? init.body : ""}`.trim());
      }
      if (url.startsWith("https://api.github.com/repos/owner/janus/deployments?")) {
        return json([]);
      }
      if (url === "https://api.github.com/repos/owner/janus/git/ref/heads/main") {
        return json({ object: { sha: head } });
      }
      if (url === "https://api.github.com/repos/owner/janus/deployments") {
        return json({ id: 7, sha: head });
      }
      const application = SERVICES.find(
        (service) => url === `https://coolify.driky.lol/api/v1/applications/${service.coolifyUuid}`,
      );
      if (application !== undefined) {
        return json({
          git_branch: "main",
          watch_paths: watchPathsText(application),
          status: "running:healthy",
        });
      }
      if (url.startsWith("https://coolify.driky.lol/api/v1/deploy?")) {
        return json({ deployments: [{ deployment_uuid: "deployment-uuid" }] });
      }
      return json({ status: "finished" });
    };
    const { io: cli, out } = io(env);
    // The server deploys alone first: its record, then Coolify, then the
    // record of the outcome.
    const expectedServerPosts = [
      `https://api.github.com/repos/owner/janus/deployments/7/statuses {"state":"in_progress","log_url":"https://github.com/owner/janus/actions/runs/42"}`,
      "https://coolify.driky.lol/api/v1/deploy?uuid=sqy3fmtalnscys20xexklprd&force=true",
      `https://api.github.com/repos/owner/janus/deployments/7/statuses {"state":"success","log_url":"https://github.com/owner/janus/actions/runs/42"}`,
    ];

    // A clock that moves only when the release sleeps: the bot, which has no
    // health check, is read across a window of time.
    let time = 0;
    const clock = {
      now: () => time,
      sleep: async (ms: number) => {
        time += ms;
      },
    };

    const exitCode = await run(["release"], { ...cli, ...clock, fetch: services });

    expect({
      exitCode,
      serverPosts: posts.slice(1, 4),
      warnings: out.filter((line) => line.startsWith("::warning::")),
    }).toEqual({ exitCode: 0, serverPosts: expectedServerPosts, warnings: [] });
  });
});
