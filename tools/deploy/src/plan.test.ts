import { describe, expect, it } from "vite-plus/test";

import { buildPlan, formatPlan, planMarkdown, planService, type Git, type Plan } from "./plan.ts";
import type { Service } from "./services.ts";

const server: Service = {
  name: "janus-server",
  coolifyUuid: "server-uuid",
  stage: 1,
  watchPaths: ["apps/server/**", "api/openapi.json"],
  healthChecked: true,
};

const bot: Service = {
  name: "janus-bot",
  coolifyUuid: "bot-uuid",
  stage: 2,
  watchPaths: ["apps/bot/**"],
  healthChecked: false,
};

const web: Service = {
  name: "janus-web",
  coolifyUuid: "web-uuid",
  stage: 2,
  watchPaths: ["apps/web/**"],
  healthChecked: true,
};

// Commits are SHA-256 object IDs in this repository: 64 hex characters.
const head = "a".repeat(64);
const recorded = "b".repeat(64);

// A history where `recorded` and `head` exist, each pair of `ancestry` is
// [ancestor, descendant] and `changed` lists the files that differ from
// `recorded` to `head`. Every commit is its own ancestor, as for `git
// merge-base --is-ancestor`.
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
    changedFiles: async (from, to) => {
      if (from !== recorded || to !== head) {
        throw new Error(`Unexpected diff ${from}..${to}`);
      }
      return changed;
    },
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

  // A re-run of an older workflow run, after a newer release went out.
  it("never rolls back a service whose last deploy is newer than this commit", async () => {
    const git = fakeGit({ ancestry: [[head, recorded]] });
    const expected = {
      service: server,
      deploy: false,
      reason:
        "last deployed from bbbbbbbbbbbb, which is newer than this commit; a release never rolls back",
    };

    expect(await planService(server, recorded, head, git)).toEqual(expected);
  });

  // main was force-pushed past the recorded commit, which the fresh clone
  // then no longer has.
  it("deploys a service whose last deployed commit is not in this clone's history", async () => {
    const git = fakeGit({ commits: [head] });
    const expected = {
      service: server,
      deploy: true,
      reason:
        "last deployed from bbbbbbbbbbbb, which is not in this clone's history (main was rewritten)",
    };

    expect(await planService(server, recorded, head, git)).toEqual(expected);
  });

  // main was rewritten, but the clone still has the old commit, for example
  // through a branch that contains it.
  it("deploys a service whose last deployed commit is not an ancestor of this one", async () => {
    const expected = {
      service: server,
      deploy: true,
      reason:
        "last deployed from bbbbbbbbbbbb, which is not an ancestor of this commit (main was rewritten)",
    };

    expect(await planService(server, recorded, head, fakeGit({}))).toEqual(expected);
  });

  it("deploys a service when a changed file matches one of its paths", async () => {
    const changedFile = "apps/server/lib/server.ex";
    const git = fakeGit({ ancestry: [[recorded, head]], changed: [changedFile] });
    const expected = {
      service: server,
      deploy: true,
      reason: "1 changed file since bbbbbbbbbbbb matches its paths: apps/server/lib/server.ex",
    };

    expect(await planService(server, recorded, head, git)).toEqual(expected);
  });

  it("skips a service when no changed file matches its paths", async () => {
    const git = fakeGit({
      ancestry: [[recorded, head]],
      changed: ["docs/design.md", "apps/web/src/app.html"],
    });
    const expected = { service: server, deploy: false, reason: "unchanged since bbbbbbbbbbbb" };

    expect(await planService(server, recorded, head, git)).toEqual(expected);
  });

  it("names the first three matching files and counts the rest", async () => {
    const changed = [
      "apps/server/lib/a.ex",
      "apps/server/lib/b.ex",
      "docs/design.md",
      "apps/server/lib/c.ex",
      "apps/server/lib/d.ex",
      "api/openapi.json",
    ];
    const git = fakeGit({ ancestry: [[recorded, head]], changed });
    const expected = {
      service: server,
      deploy: true,
      reason:
        "5 changed files since bbbbbbbbbbbb match its paths: apps/server/lib/a.ex, apps/server/lib/b.ex, apps/server/lib/c.ex and 2 more",
    };

    expect(await planService(server, recorded, head, git)).toEqual(expected);
  });

  // apps/server/.dockerignore decides what goes into the server's image.
  it("counts a file whose name starts with a dot inside a watched folder as a match", async () => {
    const changedFile = "apps/server/.dockerignore";
    const git = fakeGit({ ancestry: [[recorded, head]], changed: [changedFile] });
    const expected = {
      service: server,
      deploy: true,
      reason: "1 changed file since bbbbbbbbbbbb matches its paths: apps/server/.dockerignore",
    };

    expect(await planService(server, recorded, head, git)).toEqual(expected);
  });
});

describe("buildPlan", () => {
  it("groups the services to deploy by stage, lowest first", async () => {
    const services = [web, bot, server];
    const previous = new Map([
      [server, null],
      [bot, head],
      [web, null],
    ]);
    const expectedStages = [
      { number: 1, services: [server] },
      { number: 2, services: [web] },
    ];

    const plan = await buildPlan(
      services,
      head,
      (service) => previous.get(service) ?? null,
      fakeGit({}),
    );

    expect(plan.stages).toEqual(expectedStages);
  });
});

describe("formatPlan", () => {
  it("lists every service's decision, then the stages to deploy", () => {
    const plan: Plan = {
      head,
      entries: [
        { service: server, deploy: true, reason: "no previous deploy recorded" },
        { service: bot, deploy: false, reason: "already deployed from this commit" },
        { service: web, deploy: true, reason: "no previous deploy recorded" },
      ],
      stages: [
        { number: 1, services: [server] },
        { number: 2, services: [web] },
      ],
    };
    const expected = [
      "Deploy plan for aaaaaaaaaaaa:",
      "  janus-server  deploy  no previous deploy recorded",
      "  janus-bot     skip    already deployed from this commit",
      "  janus-web     deploy  no previous deploy recorded",
      "Stage 1: janus-server",
      "Stage 2: janus-web",
    ].join("\n");

    expect(formatPlan(plan)).toBe(expected);
  });

  it("says so when there is nothing to deploy", () => {
    const plan: Plan = {
      head,
      entries: [{ service: server, deploy: false, reason: "already deployed from this commit" }],
      stages: [],
    };
    const expected = [
      "Deploy plan for aaaaaaaaaaaa:",
      "  janus-server  skip    already deployed from this commit",
      "Nothing to deploy.",
    ].join("\n");

    expect(formatPlan(plan)).toBe(expected);
  });

  // A changed file's name is part of the reason. A line break in it would
  // start a log line of its own, which GitHub Actions reads as a workflow
  // command when it starts with `::` (a forged annotation, or
  // ::stop-commands::), so it shows as text instead, as git quotes it.
  it.each([
    {
      label: "a line feed",
      reason: "1 changed file matches its paths: apps/web/a\n::error::forged.ts",
      shown: "1 changed file matches its paths: apps/web/a\\n::error::forged.ts",
    },
    {
      label: "a carriage return",
      reason: "1 changed file matches its paths: apps/web/a\r::error::forged.ts",
      shown: "1 changed file matches its paths: apps/web/a\\r::error::forged.ts",
    },
  ])("escapes $label in a reason so it stays on its service's line", ({ reason, shown }) => {
    const plan: Plan = {
      head,
      entries: [{ service: web, deploy: true, reason }],
      stages: [{ number: 2, services: [web] }],
    };
    const expectedLine = `  janus-web  deploy  ${shown}`;

    expect(formatPlan(plan).split("\n")).toContain(expectedLine);
  });
});

describe("planMarkdown", () => {
  it("renders the plan as a table for the job summary", () => {
    const plan: Plan = {
      head,
      entries: [
        { service: server, deploy: true, reason: "no previous deploy recorded" },
        { service: bot, deploy: false, reason: "already deployed from this commit" },
      ],
      stages: [{ number: 1, services: [server] }],
    };
    const expected = [
      "### Deploy plan for `aaaaaaaaaaaa`",
      "",
      "| Service | Stage | Action | Reason |",
      "| --- | --- | --- | --- |",
      "| janus-server | 1 | deploy | no previous deploy recorded |",
      "| janus-bot | 2 | skip | already deployed from this commit |",
      "",
    ].join("\n");

    expect(planMarkdown(plan)).toBe(expected);
  });

  // A changed file's name is part of the reason, and git allows any
  // character in it but NUL.
  it.each([
    {
      label: "a pipe",
      reason: "1 changed file matches its paths: apps/web/a|b.ts",
      cell: "1 changed file matches its paths: apps/web/a\\|b.ts",
    },
    {
      label: "a line break",
      reason: "1 changed file matches its paths: apps/web/a\nb.ts",
      cell: "1 changed file matches its paths: apps/web/a\\nb.ts",
    },
    {
      label: "a carriage return",
      reason: "1 changed file matches its paths: apps/web/a\rb.ts",
      cell: "1 changed file matches its paths: apps/web/a\\rb.ts",
    },
  ])("escapes $label in a reason so the row keeps its cells", ({ reason, cell }) => {
    const plan: Plan = {
      head,
      entries: [{ service: web, deploy: true, reason }],
      stages: [{ number: 2, services: [web] }],
    };
    const expectedRow = `| janus-web | 2 | deploy | ${cell} |`;

    expect(planMarkdown(plan).split("\n")).toContain(expectedRow);
  });
});
