import type { DeployResult } from "./deploy-service.ts";
import type { GitHub } from "./github.ts";
import type { Log } from "./log.ts";
import { buildPlan, formatPlan, type Git } from "./plan.ts";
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
    const results = await Promise.all(stage.services.map((service) => options.deploy(service)));
    let failed = false;
    for (const result of results) {
      if (!result.ok) {
        log.error(result.error);
        failed = true;
      }
    }
    if (failed) {
      for (const later of plan.stages.slice(index + 1)) {
        const names = later.services.map((service) => service.name).join(", ");
        log.info(`Skipped stage ${later.number} (${names}) because stage ${stage.number} failed.`);
      }
      return 1;
    }
  }
  return 0;
}
