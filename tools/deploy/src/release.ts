import type { DeployResult } from "./deploy-service.ts";
import type { GitHub } from "./github.ts";
import { HttpError } from "./http.ts";
import type { Log } from "./log.ts";
import { buildPlan, formatPlan, planMarkdown, shortSha, type Git, type Stage } from "./plan.ts";
import { readRetrying } from "./retry.ts";
import type { Service } from "./services.ts";

export type ReleaseOptions = {
  readonly services: readonly Service[];
  // The commit this run released, which passed CI.
  readonly head: string;
  // The branch releases come from, which every Coolify resource tracks.
  readonly branch: string;
  readonly git: Git;
  readonly github: GitHub;
  // Deploys one service through Coolify (deployService).
  readonly deploy: (service: Service) => Promise<DeployResult>;
  readonly log: Log;
  // The workflow run's page, linked from each deployment record.
  readonly logUrl: string;
  // Appends Markdown to the job summary.
  readonly writeSummary: (markdown: string) => Promise<void>;
  readonly now: () => number;
  readonly sleep: (ms: number) => Promise<void>;
  // The wait before a read that failed for a transient reason is tried
  // again.
  readonly retryIntervalMs: number;
};

// The task a service's deployments are recorded under on GitHub.
export function deployTask(service: Service): string {
  return `deploy:${service.name}`;
}

// The commit each service was last deployed from, null when none is
// recorded.
export async function readRecords(
  services: readonly Service[],
  github: GitHub,
): Promise<Map<Service, string | null>> {
  const records = new Map<Service, string | null>();
  for (const service of services) {
    records.set(service, await github.lastDeployedSha(deployTask(service)));
  }
  return records;
}

// Deploys the services whose paths changed since their last recorded
// deploy, stage by stage, and returns the exit code.
export async function release(options: ReleaseOptions): Promise<number> {
  const { services, head, git, github, log } = options;
  let records: Map<Service, string | null>;
  try {
    records = await readRecords(services, github);
  } catch (error) {
    const message = error instanceof Error ? error.message : String(error);
    log.error(
      `Could not read the deployment records on GitHub, so nothing was deployed: ${message}`,
    );
    return 1;
  }
  const plan = await buildPlan(services, head, (service) => records.get(service) ?? null, git);
  log.info(formatPlan(plan));
  await options.writeSummary(planMarkdown(plan));
  const mainTip: MainTip = { movedOnTo: null };
  for (const [index, stage] of plan.stages.entries()) {
    // Coolify deploys the tip of the branch, not a given commit (it cannot
    // take SHA-256 IDs), so once the branch moved on, a deploy would ship
    // commits whose checks have not passed. The newer push's run deploys
    // them: the records still lag behind, so nothing is lost.
    let tip: string;
    try {
      tip = await readRetrying(
        () => github.branchSha(options.branch),
        `Reading ${options.branch} on GitHub`,
        { log, now: options.now, sleep: options.sleep, intervalMs: options.retryIntervalMs },
      );
    } catch (error) {
      log.error(
        `Could not read ${options.branch} on GitHub before stage ${stage.number} (${stageNames(stage)}), so it was not deployed: ${messageOf(error)}`,
      );
      skipStages(plan.stages.slice(index + 1), `${options.branch} could not be read`, log);
      return 1;
    }
    if (tip !== head) {
      const newer = shortSha(tip);
      log.warning(
        `${options.branch} moved on to ${newer} before stage ${stage.number} (${stageNames(stage)}), so a deploy would ship commits whose checks have not passed. The run of the newer push deploys them.`,
      );
      return 0;
    }
    const results = await Promise.all(
      stage.services.map((service) => deployRecorded(service, options, mainTip)),
    );
    let failed = false;
    for (const result of results) {
      if (result !== NOT_DEPLOYED && !result.ok) {
        log.error(result.error);
        failed = true;
      }
    }
    const later = plan.stages.slice(index + 1);
    if (failed) {
      skipStages(later, `stage ${stage.number} failed`, log);
      return 1;
    }
    // Main moved on during the stage: as before a stage, the newer push's
    // run deploys the rest.
    if (results.includes(NOT_DEPLOYED)) {
      skipStages(later, `${options.branch} moved on`, log);
      return 0;
    }
  }
  return 0;
}

function skipStages(stages: readonly Stage[], because: string, log: Log): void {
  for (const stage of stages) {
    log.info(`Skipped stage ${stage.number} (${stageNames(stage)}) because ${because}.`);
  }
}

function stageNames(stage: Stage): string {
  return stage.services.map((service) => service.name).join(", ");
}

// What deployRecorded gives for a service it did not start a deploy of,
// since main moved on before.
const NOT_DEPLOYED = "not deployed";

// What the services of a release learned about main while they ran: the
// newer commit a deployment GitHub created names, once one did.
type MainTip = { movedOnTo: string | null };

// Deploys the service inside a GitHub deployment of `head`: in progress
// before Coolify starts, then success or failure. The newest successful one
// is the service's record, which the next release diffs against.
//
// A refused or unanswered record write does not stop the deploy: the
// service's record then stays on its previous commit, so the next release
// deploys it again, which is the safe way to err. The write is reported as
// a warning. A deployment GitHub created for another commit is different:
// it proves main moved on, so the service is not deployed (NOT_DEPLOYED).
//
// The services of a stage deploy side by side, and one of them can learn
// that main moved on while the other has not started its deploy yet. Main
// only moves forward, so the other one's Coolify would clone the newer
// commit too, even if its own deployment named `head` a moment earlier: no
// service starts a deploy once any service of the release saw main move on
// (`mainTip`). A service whose deploy had already started runs to its end,
// and the check after it (doubtAfterDeploy) records what it may have
// shipped.
async function deployRecorded(
  service: Service,
  options: ReleaseOptions,
  mainTip: MainTip,
): Promise<DeployResult | typeof NOT_DEPLOYED> {
  const { github, logUrl, log } = options;
  // A warning alone is easy to miss in a green run, so the job summary
  // lists the service too, with `cause` in short.
  const recordLags = async (why: string, cause: string): Promise<void> => {
    log.warning(
      `Could not record ${service.name}'s deployment on GitHub, so its record lags and the next release deploys it again: ${why}`,
    );
    await options.writeSummary(
      `\n- **${service.name}**: its deployment record was not written (${cause}), so the next release deploys it again.\n`,
    );
  };
  const lags = async (error: unknown): Promise<void> => {
    const message = messageOf(error);
    await recordLags(message, shortCause(error, message));
  };
  // A write whose failure `onFailure` reports: by default that the record
  // lags, which only the creation and the outcome written after the deploy
  // decide.
  const recording = async <T>(
    write: () => Promise<T>,
    onFailure: (error: unknown) => Promise<void> = lags,
  ): Promise<T | null> => {
    try {
      return await write();
    } catch (error) {
      await onFailure(error);
      return null;
    }
  };
  const created = await recording(() =>
    // The branch, not the commit: an environment whose deployment branches
    // are limited to main refuses a bare commit.
    github.createDeployment({
      ref: options.branch,
      task: deployTask(service),
      description: `Deploy ${service.name} to production`,
    }),
  );
  // Main moved on to `tip` before this service's deploy started, which
  // `how` may say more of: the service is not deployed, and its deployment
  // `id`, if any, ends as `error` with `description`. Without that status
  // the deployment stays pending, which no record reads as a deploy, so a
  // refused one is only worth a warning.
  const notDeployed = async (
    tip: string,
    how: string,
    id: number | null,
    description: string,
  ): Promise<typeof NOT_DEPLOYED> => {
    const newer = shortSha(tip);
    log.warning(
      `${options.branch} moved on to ${newer} before ${service.name} deployed${how}, so a deploy would ship commits whose checks have not passed. The run of the newer push deploys it.`,
    );
    await options.writeSummary(
      `\n- **${service.name}**: not deployed, since ${options.branch} moved on to ${newer} before its deploy started; the run of the newer push deploys it.\n`,
    );
    if (id !== null) {
      await recording(
        () => github.setDeploymentStatus(id, "error", logUrl, description),
        async (error) => {
          log.warning(
            `Could not mark ${service.name}'s deployment as not deployed on GitHub: ${messageOf(error)}`,
          );
        },
      );
    }
    return NOT_DEPLOYED;
  };
  // GitHub resolves the branch when it creates the deployment. When main
  // moved on since the check before the stage, Coolify, which clones main
  // later, would ship commits whose checks have not passed: as before a
  // stage, the service is not deployed, and the newer push's run deploys
  // it. Its record lags, so nothing is lost.
  if (created !== null && created.sha !== options.head) {
    // Before any wait, so a service of the stage that has not started its
    // deploy sees it.
    mainTip.movedOnTo ??= created.sha;
    const newer = shortSha(created.sha);
    const released = shortSha(options.head);
    return notDeployed(
      created.sha,
      " (GitHub created its deployment for that commit)",
      created.id,
      `created for ${newer}, not the released ${released}: ${options.branch} moved on, so it was not deployed`,
    );
  }
  const id = created?.id ?? null;
  if (id !== null) {
    // The outcome written after the deploy is the record, so a refused
    // in progress status alone leaves it right.
    await recording(
      () => github.setDeploymentStatus(id, "in_progress", logUrl),
      async (error) => {
        log.warning(
          `Could not mark ${service.name}'s deployment as in progress on GitHub; its outcome is recorded after the deploy: ${messageOf(error)}`,
        );
      },
    );
  }
  // Another service of the release saw main move on while this one wrote
  // its records.
  if (mainTip.movedOnTo !== null) {
    const newer = shortSha(mainTip.movedOnTo);
    return notDeployed(
      mainTip.movedOnTo,
      "",
      id,
      `not deployed: ${options.branch} moved on to ${newer} before the deploy started`,
    );
  }
  const result = await options.deploy(service);
  const doubt = result.ok ? await doubtAfterDeploy(service, options) : null;
  if (doubt !== null) {
    log.warning(doubt.warning);
    // A run that only warns stays green, and this is the one green outcome
    // where production may run a commit whose checks have not passed.
    await options.writeSummary(`\n- **${service.name}**: ${doubt.summary}\n`);
    if (id !== null) {
      await recording(() => github.setDeploymentStatus(id, "error", logUrl, doubt.description));
    }
    return result;
  }
  if (id !== null) {
    const state = result.ok ? "success" : "failure";
    await recording(() => github.setDeploymentStatus(id, state, logUrl));
  }
  return result;
}

function messageOf(error: unknown): string {
  return error instanceof Error ? error.message : String(error);
}

// A failed record write in a few words, for the job summary: GitHub's
// status code, or that it did not answer; any other error by its message.
function shortCause(error: unknown, message: string): string {
  if (!(error instanceof HttpError)) {
    return message;
  }
  return error.status === null ? "GitHub did not answer" : `GitHub answered ${error.status}`;
}

// Why a successful deploy's record cannot say it shipped `head`: a warning
// for the log, a line for the job summary and a description for the record.
type Doubt = {
  readonly warning: string;
  readonly summary: string;
  readonly description: string;
};

// Coolify clones main when the queued deployment starts, which can be after
// the check before the stage. When main moved on meanwhile, or cannot be
// read to tell, the deploy may have shipped commits whose checks have not
// passed, so its record must not say it deployed `head`: it lags, and the
// next release deploys the service again. Null when main still points at
// `head`.
async function doubtAfterDeploy(service: Service, options: ReleaseOptions): Promise<Doubt | null> {
  const { branch, head } = options;
  const unchecked = "so Coolify may have shipped commits whose checks have not passed";
  let tip: string;
  try {
    tip = await options.github.branchSha(branch);
  } catch (error) {
    const message = error instanceof Error ? error.message : String(error);
    return {
      warning: `Could not read ${branch} after ${service.name} deployed, ${unchecked}. Its record says it was not deployed, and the next release deploys it again: ${message}`,
      summary: `${branch} could not be read after its deploy, so production may run a newer commit whose checks have not passed; the next release deploys it again.`,
      description: `could not read ${branch} after the deploy, so it may have shipped unchecked commits`,
    };
  }
  if (tip === head) {
    return null;
  }
  const newer = shortSha(tip);
  return {
    warning: `${branch} moved on to ${newer} while ${service.name} deployed, ${unchecked}. Its record says it was not deployed, and the run of the newer push deploys it again.`,
    summary: `${branch} moved on to ${newer} during its deploy, so production may run that commit, whose checks have not passed; the run of the newer push deploys it again.`,
    description: `${branch} moved on to ${newer} during the deploy, so it may have shipped unchecked commits`,
  };
}
