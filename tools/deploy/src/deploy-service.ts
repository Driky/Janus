import type { Coolify, Deployment } from "./coolify.ts";
import { HttpError } from "./http.ts";
import type { Log } from "./log.ts";
import type { Service } from "./services.ts";

export type DeployOptions = {
  readonly coolify: Coolify;
  readonly log: Log;
  // The branch the Coolify resource must track.
  readonly branch: string;
  readonly now: () => number;
  readonly sleep: (ms: number) => Promise<void>;
  readonly pollIntervalMs: number;
  // How long a deployment may take, from its start to `finished`.
  readonly deploymentTimeoutMs: number;
  // How long the application may take to report healthy once deployed.
  readonly healthTimeoutMs: number;
};

// Deployment statuses that are not final yet.
const WAITING = new Set(["queued", "in_progress"]);

export type DeployResult = { readonly ok: true } | { readonly ok: false; readonly error: string };

// Deploys one service through Coolify: checks its resource, starts a forced
// deploy, waits for the deployment to finish, then for the application to
// run healthy.
// A request that fails for good ends the deploy with its message.
export async function deployService(
  service: Service,
  options: DeployOptions,
): Promise<DeployResult> {
  try {
    return await deploySteps(service, options);
  } catch (error) {
    const message = error instanceof Error ? error.message : String(error);
    return { ok: false, error: `Deploying ${service.name} failed: ${message}` };
  }
}

async function deploySteps(service: Service, options: DeployOptions): Promise<DeployResult> {
  const { coolify, branch } = options;
  // Coolify deploys the tip of the branch its resource tracks, whatever
  // commit this run checked.
  const application = await coolify.application(service.coolifyUuid);
  if (application.gitBranch !== branch) {
    const tracked = application.gitBranch;
    return {
      ok: false,
      error: `${service.name}'s Coolify resource tracks the branch ${tracked}, not ${branch}, so a deploy would ship ${tracked}. Set its branch to ${branch}.`,
    };
  }
  if (!samePatterns(application.watchPaths, service.watchPaths)) {
    const theirs = application.watchPaths.join(", ") || "none";
    const ours = service.watchPaths.join(", ");
    options.log.warning(
      `${service.name}'s Coolify watch paths (${theirs}) differ from tools/deploy's (${ours}). Set them to the output of: node tools/deploy/src/main.ts watch-paths ${service.name}`,
    );
  }
  const deploymentUuid = await coolify.deploy(service.coolifyUuid);
  const started = options.now();
  let deployment: Deployment | null = null;
  for (;;) {
    const read = await retrying(
      () => coolify.deployment(deploymentUuid),
      `Reading ${service.name}'s Coolify deployment`,
      options.log,
    );
    // Named once, by the first answer: its dashboard page when Coolify
    // gives one, which shows the build log this tool never prints.
    if (deployment === null && read !== null) {
      const where =
        read.url === null ? ` as Coolify deployment ${deploymentUuid}` : `, see ${read.url}`;
      options.log.info(`${service.name}: deploying${where}`);
    }
    deployment = read ?? deployment;
    if (deployment !== null && !WAITING.has(deployment.status)) {
      break;
    }
    if (options.now() - started >= options.deploymentTimeoutMs) {
      const limit = minutes(options.deploymentTimeoutMs);
      const status = deployment?.status ?? "unknown";
      return {
        ok: false,
        error: `${service.name}'s Coolify deployment ${deploymentUuid} did not finish within ${limit}; its last status was ${status}.`,
      };
    }
    await options.sleep(options.pollIntervalMs);
  }
  // "failed", "cancelled-by-user" and "skipped" end it too, and so does any
  // status this tool does not know.
  if (deployment.status !== "finished") {
    return {
      ok: false,
      error: `${service.name}'s Coolify deployment ${deploymentUuid} ended as ${deployment.status}.`,
    };
  }
  const deployed = options.now();
  let status = (await coolify.application(service.coolifyUuid)).status;
  while (!isUp(service, status)) {
    if (options.now() - deployed >= options.healthTimeoutMs) {
      const limit = minutes(options.healthTimeoutMs);
      const wanted = service.healthChecked ? "running:healthy" : "running";
      return {
        ok: false,
        error: `${service.name} did not report ${wanted} within ${limit} of its deploy; its last status was ${status}.`,
      };
    }
    await options.sleep(options.pollIntervalMs);
    status = (await coolify.application(service.coolifyUuid)).status;
  }
  return { ok: true };
}

// The order of the patterns does not matter.
function samePatterns(first: readonly string[], second: readonly string[]): boolean {
  const sorted = (patterns: readonly string[]): string => [...patterns].sort().join("\n");
  return sorted(first) === sorted(second);
}

function minutes(ms: number): string {
  const count = ms / 60_000;
  return count === 1 ? "1 minute" : `${count} minutes`;
}

// Runs one read of a poll. A read that got no answer or a server error
// (5xx) is worth another try: it logs a warning and gives null. Any other
// error ends the poll.
async function retrying<T>(read: () => Promise<T>, what: string, log: Log): Promise<T | null> {
  try {
    return await read();
  } catch (error) {
    if (error instanceof HttpError && (error.status === null || error.status >= 500)) {
      log.warning(`${what} failed, retrying: ${error.message}`);
      return null;
    }
    throw error;
  }
}

// A health-checked service is up once its health check passes; one without
// a health check never gets past running:unknown, so running is enough.
function isUp(service: Service, status: string): boolean {
  return service.healthChecked ? status === "running:healthy" : status.startsWith("running");
}
