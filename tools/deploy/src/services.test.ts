import { describe, expect, it } from "vite-plus/test";

import { planService, type Git } from "./plan.ts";
import { findService, SERVICES, watchPathsText, type Service } from "./services.ts";

describe("watchPathsText", () => {
  it("lists the service's patterns one per line, as Coolify's Watch paths setting takes them", () => {
    const service: Service = {
      name: "janus-web",
      coolifyUuid: "web-uuid",
      stage: 2,
      watchPaths: ["apps/web/**", "package.json"],
      healthChecked: true,
    };
    const expected = "apps/web/**\npackage.json";

    expect(watchPathsText(service)).toBe(expected);
  });
});

describe("findService", () => {
  it("refuses an unknown name and lists the known ones", () => {
    const unknownName = "janus-worker";
    const expected =
      "Unknown service janus-worker. Known services: janus-server, janus-bot, janus-web.";

    expect(() => findService(SERVICES, unknownName)).toThrow(expected);
  });
});

describe("SERVICES", () => {
  // SHA-256 commit IDs: 64 hex characters.
  const previous = "b".repeat(64);
  const head = "a".repeat(64);

  // The paths the README and the comment in services.ts promise, through
  // the real table and the plan's own matching.
  it.each([
    { path: "apps/server/lib/server/application.ex", deployed: ["janus-server"] },
    { path: "apps/server/.dockerignore", deployed: ["janus-server"] },
    { path: "api/openapi.json", deployed: ["janus-server"] },
    { path: "apps/bot/lib/bot/application.ex", deployed: ["janus-bot"] },
    { path: "packages/client_ex/lib/janus/client/client.ex", deployed: ["janus-bot"] },
    { path: "apps/web/src/routes/+page.svelte", deployed: ["janus-web"] },
    { path: "packages/client_ts/src/openapi.ts", deployed: ["janus-web"] },
    { path: "package.json", deployed: ["janus-web"] },
    { path: "pnpm-lock.yaml", deployed: ["janus-web"] },
    { path: "pnpm-workspace.yaml", deployed: ["janus-web"] },
    { path: "mise.toml", deployed: [] },
    { path: "docs/design.md", deployed: [] },
    { path: "tools/deploy/src/plan.ts", deployed: [] },
    { path: ".github/workflows/ci.yml", deployed: [] },
    { path: "README.md", deployed: [] },
  ])("a change to $path deploys $deployed", async ({ path, deployed }) => {
    // `previous` is an ancestor of `head`, and only `path` changed.
    const git: Git = {
      commitExists: async () => true,
      isAncestor: async (ancestor) => ancestor === previous,
      changedFiles: async () => [path],
    };

    const entries = await Promise.all(
      SERVICES.map((service) => planService(service, previous, head, git)),
    );

    expect(entries.filter((entry) => entry.deploy).map((entry) => entry.service.name)).toEqual(
      deployed,
    );
  });
});
