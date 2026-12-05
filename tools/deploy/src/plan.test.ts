import { describe, expect, it } from "vite-plus/test";

import { planService, type Git } from "./plan.ts";
import type { Service } from "./services.ts";

const server: Service = {
  name: "janus-server",
  coolifyUuid: "server-uuid",
  stage: 1,
  watchPaths: ["apps/server/**", "api/openapi.json"],
  healthChecked: true,
};

// Commits are SHA-256 object IDs in this repository: 64 hex characters.
const head = "a".repeat(64);
const recorded = "b".repeat(64);

// A history where each pair is [ancestor, descendant]; every commit is its
// own ancestor, as for `git merge-base --is-ancestor`.
function fakeGit({
  commits = [head, recorded],
  ancestry = [],
  changed = [],
}: {
  commits?: string[];
  ancestry?: [string, string][];
  changed?: string[];
}): Git {
  return {
    commitExists: async (sha) => commits.includes(sha),
    isAncestor: async (ancestor, descendant) =>
      ancestor === descendant ||
      ancestry.some(([first, second]) => first === ancestor && second === descendant),
    changedFiles: async () => changed,
  };
}

describe("planService", () => {
  it("deploys a service with no previous deploy recorded", async () => {
    const expected = { service: server, deploy: true, reason: "no previous deploy recorded" };

    expect(await planService(server, null, head, fakeGit({}))).toEqual(expected);
  });

  it("skips a service already deployed from this commit", async () => {
    const expected = {
      service: server,
      deploy: false,
      reason: "already deployed from this commit",
    };

    expect(await planService(server, head, head, fakeGit({}))).toEqual(expected);
  });
});
