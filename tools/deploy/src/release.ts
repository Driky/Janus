import type { DeployResult } from "./deploy-service.ts";
import type { GitHub } from "./github.ts";
import type { Log } from "./log.ts";
import { buildPlan, formatPlan, shortSha, type Git, type Stage } from "./plan.ts";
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
};

// The task a service's deployments are recorded under on GitHub.
export function deployTask(service: Service): string {
  return `deploy:${service.name}`;
}

// Deploys the services whose paths changed since their last recorded
// deploy, stage by stage, and returns the exit code.
export async function release(options: ReleaseOptions): Promise<number> {
  const { services, head, git, github, log } = options;
  const records = new Map<Service, string | null>();
  for (const service of services) {
    records.set(service, await github.lastDeployedSha(deployTask(service)));
  }
  const plan = await buildPlan(services, head, (service) => records.get(service) ?? null, git);
  log.info(formatPlan(plan));
  for (const [index, stage] of plan.stages.entries()) {
    // Coolify deploys the tip of the branch, not a given commit (it cannot
    // take SHA-256 IDs), so once the branch moved on, a deploy would ship
    // commits whose checks have not passed. The newer push's run deploys
    // them: the records still lag behind, so nothing is lost.
    const tip = await github.branchSha(options.branch);
    if (tip !== head) {
      const newer = shortSha(tip);
      log.warning(
        `${options.branch} moved on to ${newer} before stage ${stage.number} (${stageNames(stage)}), so a deploy would ship commits whose checks have not passed. The run of the newer push deploys them.`,
      );
      return 0;
    }
    const results = await Promise.all(
      stage.services.map((service) => deployRecorded(service, options)),
    );
    let failed = false;
    for (const result of results) {
      if (!result.ok) {
        log.error(result.error);
        failed = true;
      }
    }
    if (failed) {
      for (const later of plan.stages.slice(index + 1)) {
        log.info(
          `Skipped stage ${later.number} (${stageNames(later)}) because stage ${stage.number} failed.`,
        );
      }
      return 1;
    }
  }
  return 0;
}

function stageNames(stage: Stage): string {
  return stage.services.map((service) => service.name).join(", ");
}

// Deploys the service inside a GitHub deployment of `head`: in progress
// before Coolify starts, then success or failure. The newest successful one
// is the service's record, which the next release diffs against.
async function deployRecorded(service: Service, options: ReleaseOptions): Promise<DeployResult> {
  const { github, logUrl } = options;
  const id = await github.createDeployment({
    ref: options.head,
    task: deployTask(service),
    description: `Deploy ${service.name} to production`,
  });
  await github.setDeploymentStatus(id, "in_progress", logUrl);
  const result = await options.deploy(service);
  await github.setDeploymentStatus(id, result.ok ? "success" : "failure", logUrl);
  return result;
}
