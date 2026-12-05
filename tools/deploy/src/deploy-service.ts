import type { Coolify, Deployment } from "./coolify.ts";
import { HttpError } from "./http.ts";
import type { Log } from "./log.ts";
import { readRetrying } from "./retry.ts";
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

// How long a service without a health check must keep reporting running,
// from its first running read, to count as deployed. Longer than Coolify's
// refresh of an application's status (a periodic container check), so the
// reads across it describe the new container, not the old one it replaced.
export const UNCHECKED_RUNNING_WINDOW_MS = 120_000;

// Deployment statuses that are not final yet.
const WAITING = new Set(["queued", "in_progress"]);

export type DeployResult = { readonly ok: true } | { readonly ok: false; readonly error: string };

// Deploys one service through Coolify: checks its resource, starts a forced
// deploy, waits for the deployment to finish, then for the application to
// run healthy. A request that fails for good ends the deploy with its
// message.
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
  const application = await readRetrying(
    () => coolify.application(service.coolifyUuid),
    `Reading ${service.name}'s Coolify application`,
    {
      log: options.log,
      now: options.now,
      sleep: options.sleep,
      intervalMs: options.pollIntervalMs,
    },
  );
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
  // Named once, by the first answer: its dashboard page when Coolify gives
  // one, which shows the build log this tool never prints.
  const nameDeployment = (first: Deployment): void => {
    const where =
      first.url === null ? ` as Coolify deployment ${deploymentUuid}` : `, see ${first.url}`;
    options.log.info(`${service.name}: deploying${where}`);
  };
  const deployment = await pollUntil(
    () => coolify.deployment(deploymentUuid),
    (answer) => (WAITING.has(answer.status) ? "wait" : "done"),
    `Reading ${service.name}'s Coolify deployment`,
    options.deploymentTimeoutMs,
    options,
    nameDeployment,
  );
  if (deployment.state === "timedOut") {
    const limit = minutes(options.deploymentTimeoutMs);
    const status = deployment.last?.status ?? "unknown";
    return {
      ok: false,
      error: `${service.name}'s Coolify deployment ${deploymentUuid} did not finish within ${limit}; its last status was ${status}.`,
    };
  }
  // "failed", "cancelled-by-user" and "skipped" end it too, and so does any
  // status this tool does not know.
  if (deployment.value.status !== "finished") {
    return {
      ok: false,
      error: `${service.name}'s Coolify deployment ${deploymentUuid} ended as ${deployment.value.status}.`,
    };
  }
  const isUp = service.healthChecked ? reportsHealthy : keepsRunning(options.now);
  const health = await pollUntil(
    () => coolify.application(service.coolifyUuid),
    (answer) => isUp(answer.status),
    `Reading ${service.name}'s Coolify application`,
    options.healthTimeoutMs,
    options,
  );
  if (health.state === "stopped") {
    const window = minutes(UNCHECKED_RUNNING_WINDOW_MS);
    const status = health.value.status;
    return {
      ok: false,
      error: `${service.name} stopped running within ${window} of first reporting running after its deploy; its status went to ${status}.`,
    };
  }
  if (health.state === "timedOut") {
    const limit = minutes(options.healthTimeoutMs);
    const window = minutes(UNCHECKED_RUNNING_WINDOW_MS);
    const wanted = service.healthChecked ? "report running:healthy" : `keep running for ${window}`;
    const status = health.last?.status ?? "unknown";
    return {
      ok: false,
      error: `${service.name} did not ${wanted} within ${limit} of its deploy; its last status was ${status}.`,
    };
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

// What one answer of a poll says: it is over, keep reading, or give up now.
type Verdict = "done" | "wait" | "stop";

type PollOutcome<T> =
  | { readonly state: "done"; readonly value: T }
  | { readonly state: "stopped"; readonly value: T }
  | { readonly state: "timedOut"; readonly last: T | null };

// Reads every poll interval until `judge` calls an answer done or stops on
// it, or until `timeoutMs` has passed since the first read. `onFirst` sees
// the first answer. Transient errors are retried (see `retrying`).
async function pollUntil<T>(
  read: () => Promise<T>,
  judge: (answer: T) => Verdict,
  what: string,
  timeoutMs: number,
  options: DeployOptions,
  onFirst: (answer: T) => void = () => {},
): Promise<PollOutcome<T>> {
  const started = options.now();
  let last: T | null = null;
  for (;;) {
    const answer = await retrying(read, what, options.log);
    if (answer !== null) {
      if (last === null) {
        onFirst(answer);
      }
      last = answer;
      const verdict = judge(answer);
      if (verdict === "done") {
        return { state: "done", value: answer };
      }
      if (verdict === "stop") {
        return { state: "stopped", value: answer };
      }
    }
    if (options.now() - started >= timeoutMs) {
      return { state: "timedOut", last };
    }
    await options.sleep(options.pollIntervalMs);
  }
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

// A health-checked service is up once its health check passes: Coolify only
// finishes a rolling update once the new container passed it.
function reportsHealthy(status: string): Verdict {
  return status === "running:healthy" ? "done" : "wait";
}

// A service without a health check never gets past running:unknown, and
// its first running read may still describe the old container, so it is up
// once it kept reporting running for the window. A status that is not
// running before the first running one may be the old container being
// replaced, so it waits; once running, any other status within the window
// is the new container failing, and stops the wait at once.
function keepsRunning(now: () => number): (status: string) => Verdict {
  let firstRunningAt: number | null = null;
  return (status) => {
    if (!status.startsWith("running")) {
      return firstRunningAt === null ? "wait" : "stop";
    }
    firstRunningAt ??= now();
    return now() - firstRunningAt >= UNCHECKED_RUNNING_WINDOW_MS ? "done" : "wait";
  };
}
