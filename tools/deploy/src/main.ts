// The deploy tool's command line. Run it with Node.js from the repository
// root, for example: node tools/deploy/src/main.ts plan --base <commit>

import { appendFile } from "node:fs/promises";
import { setTimeout as delay } from "node:timers/promises";
import { parseArgs } from "node:util";

import { coolifyApi } from "./coolify.ts";
import { deployService, type DeployOptions } from "./deploy-service.ts";
import { headSha, localGit } from "./git.ts";
import { annotationLog, type Log } from "./log.ts";
import { gitHubApi, type GitHub } from "./github.ts";
import { buildPlan, formatPlan, planMarkdown } from "./plan.ts";
import { readRecords, release } from "./release.ts";
import {
  COOLIFY_BASE_URL,
  findService,
  RELEASE_BRANCH,
  SERVICES,
  watchPathsText,
  type Service,
} from "./services.ts";

type Env = Readonly<Record<string, string | undefined>>;

// What a command reaches outside itself, so tests can stand in for it.
export type Io = {
  readonly env: Env;
  // The repository's root, where git runs.
  readonly cwd: string;
  // Writes a line to standard output.
  readonly out: (line: string) => void;
  readonly fetch: typeof fetch;
  readonly now: () => number;
  readonly sleep: (ms: number) => Promise<void>;
};

export const USAGE = `Usage: node tools/deploy/src/main.ts <command>

Commands:
  plan [--base <commit>]
      Prints which services a release of HEAD would deploy, and in which
      stages, without deploying or recording anything. Diffs against each
      service's last recorded deploy (needs GITHUB_TOKEN and
      GITHUB_REPOSITORY), or against <commit> for every service.
  release
      Deploys the services whose paths changed since their last recorded
      deploy, server first, and records each deploy on GitHub. Run by CI.
  deploy-service <service> [--branch <branch>]
      Deploys one service through Coolify now (forced), without a plan or a
      record, and waits for it to run healthy. The resource must track
      <branch> (default main). Needs COOLIFY_TOKEN.
  watch-paths <service>
      Prints the service's paths, one per line, for Coolify's Watch paths.

release and deploy-service also take:
  --poll-interval <seconds>       between two reads of a deploy (default 5)
  --deployment-timeout <minutes>  for a deployment to finish (default 25)
  --health-timeout <minutes>      for the service to run healthy (default 5)

Services: ${SERVICES.map((service) => service.name).join(", ")}`;

// Runs the command in `argv` (the arguments after the script) and returns
// the exit code.
export async function run(argv: readonly string[], io: Io): Promise<number> {
  const log = annotationLog(io.out);
  try {
    return await runCommand(argv, io);
  } catch (error) {
    if (isUsageError(error)) {
      return usageFailure(error.message, io);
    }
    log.error(error instanceof Error ? error.message : String(error));
    return 1;
  }
}

// A command line the tool cannot read: an unknown or mistyped option, an
// option without its value or with a value it refuses, or a service it does
// not know or a wrong number of them. It exits with 2 and the usage, like an
// unknown command, never with 1, the code of a failed deploy.
function isUsageError(error: unknown): error is Error {
  if (error instanceof UsageError) {
    return true;
  }
  const code = error instanceof Error && "code" in error ? error.code : undefined;
  return typeof code === "string" && code.startsWith("ERR_PARSE_ARGS_");
}

// A command line this tool refuses after parseArgs read it.
class UsageError extends Error {
  constructor(message: string) {
    super(message);
    this.name = "UsageError";
  }
}

function usageFailure(problem: string, io: Io): number {
  annotationLog(io.out).error(problem);
  io.out(USAGE);
  return 2;
}

async function runCommand(argv: readonly string[], io: Io): Promise<number> {
  const [command, ...args] = argv;
  if (command === "plan") {
    return planCommand(args, io);
  }
  if (command === "release") {
    return releaseCommand(args, io);
  }
  if (command === "deploy-service") {
    return deployServiceCommand(args, io);
  }
  if (command === "watch-paths") {
    io.out(watchPathsText(serviceNamed(args[0] ?? "")));
    return 0;
  }
  const problem = command === undefined ? "No command given." : `Unknown command: ${command}`;
  return usageFailure(problem, io);
}

// The service a command line names. An unknown name is a command line the
// tool cannot read, not a failed deploy.
function serviceNamed(name: string): Service {
  try {
    return findService(SERVICES, name);
  } catch (error) {
    throw new UsageError(error instanceof Error ? error.message : String(error));
  }
}

// The named variables' values. Fails naming every variable that is missing
// or empty, never a value, since some hold tokens.
export function requiredEnv<const Name extends string>(
  env: Env,
  names: readonly Name[],
): Record<Name, string> {
  const missing = names.filter((name) => (env[name] ?? "") === "");
  if (missing.length > 0) {
    throw new Error(`Missing environment variables: ${missing.join(", ")}.`);
  }
  return Object.fromEntries(names.map((name) => [name, env[name]])) as Record<Name, string>;
}

// The options release and deploy-service share: how often to poll Coolify
// and how long to wait.
const TIMING_OPTIONS = {
  "poll-interval": { type: "string" },
  "deployment-timeout": { type: "string" },
  "health-timeout": { type: "string" },
} as const;

type TimingValues = { readonly [Name in keyof typeof TIMING_OPTIONS]?: string };

// The dry run: plans a release of HEAD and prints it, deploying and
// recording nothing.
async function planCommand(args: readonly string[], io: Io): Promise<number> {
  const { values } = parseArgs({ args: [...args], options: { base: { type: "string" } } });
  const base = values.base;
  // An empty base is what a failed `$(git merge-base ...)` inside the
  // argument gives; diffing against it would deploy every service.
  if (base === "") {
    throw new UsageError("--base takes a commit, not an empty value.");
  }
  const head = await headSha(io.cwd);
  const previousOf =
    base === undefined ? await recordedPrevious(gitHub(io)) : (): string | null => base;
  const plan = await buildPlan(SERVICES, head, previousOf, localGit(io.cwd));
  io.out(formatPlan(plan));
  await summaryWriter(io)(planMarkdown(plan));
  return 0;
}

// Deploys what changed on main since each service's last recorded deploy.
// Run by CI's release job, on the commit that passed the checks.
async function releaseCommand(args: readonly string[], io: Io): Promise<number> {
  const { values } = parseArgs({ args: [...args], options: TIMING_OPTIONS });
  // All of them up front, so a missing one stops the release before any
  // request, and the error names every missing one at once.
  const env = requiredEnv(io.env, [
    "COOLIFY_TOKEN",
    "GITHUB_TOKEN",
    "GITHUB_SHA",
    "GITHUB_SERVER_URL",
    "GITHUB_REPOSITORY",
    "GITHUB_RUN_ID",
  ]);
  const log = annotationLog(io.out);
  const options = deployOptions(io, values, RELEASE_BRANCH, log);
  return release({
    services: SERVICES,
    head: env.GITHUB_SHA,
    branch: RELEASE_BRANCH,
    git: localGit(io.cwd),
    github: gitHub(io),
    deploy: (service) => deployService(service, options),
    log,
    logUrl: `${env.GITHUB_SERVER_URL}/${env.GITHUB_REPOSITORY}/actions/runs/${env.GITHUB_RUN_ID}`,
    writeSummary: summaryWriter(io),
    now: io.now,
    sleep: io.sleep,
    retryIntervalMs: options.pollIntervalMs,
  });
}

async function deployServiceCommand(args: readonly string[], io: Io): Promise<number> {
  const { values, positionals } = parseArgs({
    args: [...args],
    options: { branch: { type: "string", default: RELEASE_BRANCH }, ...TIMING_OPTIONS },
    allowPositionals: true,
  });
  if (positionals.length !== 1) {
    throw new UsageError("deploy-service takes one service name.");
  }
  const service = serviceNamed(positionals[0] ?? "");
  const log = annotationLog(io.out);
  const result = await deployService(service, deployOptions(io, values, values.branch, log));
  if (!result.ok) {
    log.error(result.error);
    return 1;
  }
  log.info(`Deployed ${service.name}.`);
  return 0;
}

// What deployService needs to reach Coolify, which tracks `branch`.
function deployOptions(io: Io, values: TimingValues, branch: string, log: Log): DeployOptions {
  const { COOLIFY_TOKEN } = requiredEnv(io.env, ["COOLIFY_TOKEN"]);
  return {
    coolify: coolifyApi({ baseUrl: COOLIFY_BASE_URL, token: COOLIFY_TOKEN, fetch: io.fetch }),
    log,
    branch,
    now: io.now,
    sleep: io.sleep,
    pollIntervalMs: duration(values, "poll-interval", 5, 1_000),
    deploymentTimeoutMs: duration(values, "deployment-timeout", 25, 60_000),
    // It covers the window a service without a health check must keep
    // running for (UNCHECKED_RUNNING_WINDOW_MS, 2 minutes), plus 3 minutes
    // to start.
    healthTimeoutMs: duration(values, "health-timeout", 5, 60_000),
  };
}

// A timing flag's value, in units of `unitMs`, as milliseconds; `fallback`
// units when the flag is not given.
function duration(
  values: TimingValues,
  flag: keyof TimingValues,
  fallback: number,
  unitMs: number,
): number {
  const value = values[flag];
  if (value === undefined) {
    return fallback * unitMs;
  }
  const units = Number(value);
  if (!Number.isFinite(units) || units <= 0) {
    throw new UsageError(`--${flag} takes a positive number, not ${value}.`);
  }
  return units * unitMs;
}

// Each service's last recorded deploy, as buildPlan takes it.
async function recordedPrevious(github: GitHub): Promise<(service: Service) => string | null> {
  const records = await readRecords(SERVICES, github);
  return (service) => records.get(service) ?? null;
}

// Appends Markdown to the job summary, the file GitHub Actions names in
// GITHUB_STEP_SUMMARY; does nothing outside Actions.
function summaryWriter(io: Io): (markdown: string) => Promise<void> {
  const file = io.env["GITHUB_STEP_SUMMARY"];
  return async (markdown) => {
    if (file !== undefined && file !== "") {
      await appendFile(file, markdown);
    }
  };
}

// GitHub's API for this repository, with the run's token.
function gitHub(io: Io): GitHub {
  const { GITHUB_TOKEN, GITHUB_REPOSITORY } = requiredEnv(io.env, [
    "GITHUB_TOKEN",
    "GITHUB_REPOSITORY",
  ]);
  return gitHubApi({
    apiUrl: io.env["GITHUB_API_URL"] || "https://api.github.com",
    repository: GITHUB_REPOSITORY,
    token: GITHUB_TOKEN,
    fetch: io.fetch,
  });
}

// Run as a script (not imported by the tests): the real process, network
// and clock.
if (import.meta.main) {
  process.exitCode = await run(process.argv.slice(2), {
    env: process.env,
    cwd: process.cwd(),
    out: (line) => process.stdout.write(`${line}\n`),
    fetch: globalThis.fetch,
    now: Date.now,
    sleep: (ms) => delay(ms),
  });
}
