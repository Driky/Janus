// The services a release deploys: the one place that names them, their
// Coolify resources, their order and the paths that trigger them.

export type Service = {
  readonly name: string;
  // The Coolify application's UUID, shown in its dashboard URL.
  readonly coolifyUuid: string;
  // Lower stages deploy first; the services of one stage deploy in parallel.
  readonly stage: number;
  // Repository-root globs (`**` allowed), in the syntax of Coolify's Watch
  // paths setting and of node:path's matchesGlob. A release deploys the
  // service when a file changed since its last deploy matches one of them.
  readonly watchPaths: readonly string[];
  // Whether Coolify runs a health check on the resource. When it does, a
  // deploy counts as done only once the application reports healthy.
  readonly healthChecked: boolean;
};

export const COOLIFY_BASE_URL = "https://coolify.driky.lol";

// The branch every Coolify resource must track for a release: Coolify
// deploys the tip of that branch, not a given commit.
export const RELEASE_BRANCH = "main";

// Why these paths. Each service watches the folders its image is built from,
// whole, rather than a copy of its .dockerignore allowlist: a test-only
// change then redeploys a service, which is harmless (a minute of build),
// while a copy of each allowlist would drift from it.
//
// - janus-server: Coolify builds apps/server alone (its base directory), and
//   apps/server/.dockerignore lets in only mix.exs, mix.lock, config/, lib/
//   and priv/; the Erlang and Elixir versions are pinned in the Dockerfile,
//   not read from mise.toml. api/openapi.json is generated from the server,
//   so a change to it means the server's API changed.
// - janus-bot: its resource builds apps/bot/Dockerfile from the repository
//   root, and apps/bot/Dockerfile.dockerignore lets in the bot's mix.exs,
//   mix.lock, config/, lib/ and health check script, and packages/client_ex's
//   mix.exs and lib/, since the bot depends on the client by path.
// - janus-web: built from the repository root, and
//   apps/web/Dockerfile.dockerignore lets in the root package.json,
//   pnpm-lock.yaml and pnpm-workspace.yaml, the web app's files and
//   packages/client_ts.
//
// mise.toml, .github/, docs/, lefthook.yml, tools/ and the root READMEs
// trigger nothing. The same patterns are each Coolify resource's Watch paths
// (`node src/main.ts watch-paths <name>` prints them), which only document
// them there, since Coolify's own auto deploy is off.
//
// Server first, then the bot and the web app, so a new API is live before
// any client uses it.
export const SERVICES: readonly Service[] = [
  {
    name: "janus-server",
    coolifyUuid: "sqy3fmtalnscys20xexklprd",
    stage: 1,
    watchPaths: ["apps/server/**", "api/openapi.json"],
    healthChecked: true,
  },
  {
    name: "janus-bot",
    coolifyUuid: "rpyhbepkymqemklrp1eeuz37",
    stage: 2,
    watchPaths: ["apps/bot/**", "packages/client_ex/**"],
    // A command health check, janus-bot-healthcheck, which fails once the
    // bot lost its Discord gateway connection (see apps/bot/README.md).
    healthChecked: true,
  },
  {
    name: "janus-web",
    coolifyUuid: "1nrrcqhem1srnlrdfz5x2kem",
    stage: 2,
    watchPaths: [
      "apps/web/**",
      "packages/client_ts/**",
      "package.json",
      "pnpm-lock.yaml",
      "pnpm-workspace.yaml",
    ],
    healthChecked: true,
  },
];

// The service's patterns as Coolify's Watch paths setting takes them: one
// per line.
export function watchPathsText(service: Service): string {
  return service.watchPaths.join("\n");
}

export function findService(services: readonly Service[], name: string): Service {
  const service = services.find((candidate) => candidate.name === name);
  if (service === undefined) {
    const known = services.map((candidate) => candidate.name).join(", ");
    throw new Error(`Unknown service ${name}. Known services: ${known}.`);
  }
  return service;
}
