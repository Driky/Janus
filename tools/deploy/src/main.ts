// The deploy tool's command line. Run it with Node.js from the repository
// root, for example: node tools/deploy/src/main.ts plan --base <commit>

import { annotationLog } from "./log.ts";
import { findService, SERVICES, watchPathsText } from "./services.ts";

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
  --health-timeout <minutes>      for the service to run healthy (default 3)

Services: ${SERVICES.map((service) => service.name).join(", ")}`;

// Runs the command in `argv` (the arguments after the script) and returns
// the exit code.
export async function run(argv: readonly string[], io: Io): Promise<number> {
  const log = annotationLog(io.out);
  try {
    return await runCommand(argv, io);
  } catch (error) {
    log.error(error instanceof Error ? error.message : String(error));
    return 1;
  }
}

async function runCommand(argv: readonly string[], io: Io): Promise<number> {
  const [command, ...args] = argv;
  if (command === "watch-paths") {
    io.out(watchPathsText(findService(SERVICES, args[0] ?? "")));
    return 0;
  }
  io.out(`::error::Unknown command: ${command}`);
  io.out(USAGE);
  return 2;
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
