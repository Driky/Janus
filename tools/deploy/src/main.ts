// The deploy tool's command line. Run it with Node.js from the repository
// root, for example: node tools/deploy/src/main.ts plan --base <commit>

type Env = Readonly<Record<string, string | undefined>>;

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
