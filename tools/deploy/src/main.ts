// The deploy tool's command line. Run it with Node.js from the repository
// root, for example: node tools/deploy/src/main.ts plan --base <commit>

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

// Runs the command in `argv` (the arguments after the script) and returns
// the exit code.
export async function run(argv: readonly string[], io: Io): Promise<number> {
  const [command, ...args] = argv;
  if (command === "watch-paths") {
    io.out(watchPathsText(findService(SERVICES, args[0] ?? "")));
  }
  return 0;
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
