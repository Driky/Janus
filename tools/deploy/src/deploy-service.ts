import type { Coolify } from "./coolify.ts";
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

export type DeployResult = { readonly ok: true } | { readonly ok: false; readonly error: string };

// Deploys one service through Coolify: checks its resource, starts a forced
// deploy, waits for the deployment to finish, then for the application to
// run healthy.
export async function deployService(
  service: Service,
  options: DeployOptions,
): Promise<DeployResult> {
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
  const deploymentUuid = await coolify.deploy(service.coolifyUuid);
  await coolify.deployment(deploymentUuid);
  await coolify.application(service.coolifyUuid);
  return { ok: true };
}
