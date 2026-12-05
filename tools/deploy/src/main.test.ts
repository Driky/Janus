import { describe, expect, it } from "vite-plus/test";

import { requiredEnv, run, USAGE, type Io } from "./main.ts";

// An Io that keeps what the command prints and fails any request or sleep
// a test did not expect.
function io(env: Record<string, string> = {}): { io: Io; out: string[] } {
  const out: string[] = [];
  return {
    io: {
      env,
      cwd: "/repository",
      out: (line) => out.push(line),
      fetch: async () => {
        throw new Error("unexpected request");
      },
      now: () => 0,
      sleep: async () => {
        throw new Error("unexpected sleep");
      },
    },
    out,
  };
}

describe("requiredEnv", () => {
  it("names every missing or empty variable, and never a value", () => {
    const env = { COOLIFY_TOKEN: "secret-value", GITHUB_TOKEN: "", GITHUB_SHA: "abc" };
    const expected = "Missing environment variables: GITHUB_TOKEN, GITHUB_REPOSITORY.";

    expect(() =>
      requiredEnv(env, ["COOLIFY_TOKEN", "GITHUB_TOKEN", "GITHUB_REPOSITORY", "GITHUB_SHA"]),
    ).toThrow(expected);
  });
});

describe("run", () => {
  it("prints a service's watch paths one per line", async () => {
    const { io: cli, out } = io();
    const expected = { exitCode: 0, out: ["apps/server/**\napi/openapi.json"] };

    const exitCode = await run(["watch-paths", "janus-server"], cli);

    expect({ exitCode, out }).toEqual(expected);
  });

  it("prints the usage and exits with 2 for an unknown command", async () => {
    const { io: cli, out } = io();
    const expected = { exitCode: 2, out: ["::error::Unknown command: rollback", USAGE] };

    const exitCode = await run(["rollback"], cli);

    expect({ exitCode, out }).toEqual(expected);
  });
});
