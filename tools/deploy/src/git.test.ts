import { execFileSync } from "node:child_process";
import { mkdtempSync, mkdirSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";

import { afterEach, beforeEach, describe, expect, it } from "vite-plus/test";

import { headSha, localGit } from "./git.ts";

// A git hook runs these tests with git's repository variables set, such as
// GIT_DIR, which is absolute in a linked worktree: the code under test would
// then run git in the repository the hook belongs to, not in the test's own.
// They are cleared for each test, as git clears them when it enters another
// repository, and put back after it.
const localGitVariables = execFileSync("git", ["rev-parse", "--local-env-vars"], {
  encoding: "utf8",
})
  .split("\n")
  .filter((name) => name !== "");
let savedGitVariables: Map<string, string | undefined>;

beforeEach(() => {
  savedGitVariables = new Map(localGitVariables.map((name) => [name, process.env[name]]));
  for (const name of localGitVariables) {
    delete process.env[name];
  }
});

afterEach(() => {
  for (const [name, value] of savedGitVariables) {
    if (value === undefined) {
      delete process.env[name];
    } else {
      process.env[name] = value;
    }
  }
});

// A throwaway repository with SHA-256 object IDs, like this one. Variables a
// git hook may have set would point the commands at the outer repository.
let repository: string;
// A folder outside any repository.
let outside: string;
const gitEnv = Object.fromEntries(
  Object.entries(process.env).filter(([name]) => !name.startsWith("GIT_")),
);

function git(...args: string[]): string {
  return execFileSync(
    "git",
    ["-c", "user.name=Test", "-c", "user.email=test@example.com", ...args],
    { cwd: repository, env: gitEnv, encoding: "utf8" },
  ).trim();
}

function write(path: string, content: string): void {
  const file = join(repository, path);
  mkdirSync(dirname(file), { recursive: true });
  writeFileSync(file, content);
}

function commit(message: string): string {
  git("add", "--all");
  git("commit", "--quiet", "--message", message);
  return git("rev-parse", "HEAD");
}

beforeEach(() => {
  repository = mkdtempSync(join(tmpdir(), "deploy-git-"));
  git("init", "--quiet", "--object-format=sha256", "--initial-branch=main");
  outside = mkdtempSync(join(tmpdir(), "deploy-outside-"));
});

afterEach(() => {
  rmSync(repository, { recursive: true, force: true });
  rmSync(outside, { recursive: true, force: true });
});

describe("localGit", () => {
  it("lists a moved file under both its old and its new path", async () => {
    write("apps/server/lib/server.ex", "defmodule Server do\nend\n");
    write("docs/design.md", "# Design\n");
    const first = commit("first");
    mkdirSync(join(repository, "apps/web"));
    git("mv", "apps/server/lib/server.ex", "apps/web/server.ex");
    const second = commit("second");
    const expected = ["apps/server/lib/server.ex", "apps/web/server.ex"];

    const changed = await localGit(repository).changedFiles(first, second);

    expect(changed.toSorted()).toEqual(expected);
  });

  it.each([
    {
      label: "an older commit is an ancestor of a newer one",
      ancestor: "first",
      descendant: "second",
      expected: true,
    },
    {
      label: "a newer commit is not an ancestor of an older one",
      ancestor: "second",
      descendant: "first",
      expected: false,
    },
  ] as const)("tells that $label", async ({ ancestor, descendant, expected }) => {
    write("README.md", "first\n");
    const first = commit("first");
    write("README.md", "second\n");
    const commits = { first, second: commit("second") };

    expect(await localGit(repository).isAncestor(commits[ancestor], commits[descendant])).toBe(
      expected,
    );
  });

  it("tells that a commit missing from the clone does not exist", async () => {
    const missing = "c".repeat(64);
    write("README.md", "first\n");
    commit("first");

    expect(await localGit(repository).commitExists(missing)).toBe(false);
  });

  // Read as a missing commit, such a failure would plan every recorded
  // service as "main was rewritten".
  it.each([
    { label: "outside a repository", folder: () => outside },
    { label: "in a folder that does not exist", folder: () => join(outside, "missing") },
  ])("fails, rather than call a commit missing, when git fails $label", async ({ folder }) => {
    const commitId = "c".repeat(64);

    await expect(localGit(folder()).commitExists(commitId)).rejects.toThrow();
  });
});

describe("headSha", () => {
  it("reads the full SHA-256 ID of the commit HEAD points at", async () => {
    write("README.md", "first\n");
    const expected = commit("first");

    expect(await headSha(repository)).toBe(expected);
  });
});
