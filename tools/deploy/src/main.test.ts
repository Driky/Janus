import { describe, expect, it } from "vite-plus/test";

import { requiredEnv } from "./main.ts";

describe("requiredEnv", () => {
  it("names every missing or empty variable, and never a value", () => {
    const env = { COOLIFY_TOKEN: "secret-value", GITHUB_TOKEN: "", GITHUB_SHA: "abc" };
    const expected = "Missing environment variables: GITHUB_TOKEN, GITHUB_REPOSITORY.";

    expect(() =>
      requiredEnv(env, ["COOLIFY_TOKEN", "GITHUB_TOKEN", "GITHUB_REPOSITORY", "GITHUB_SHA"]),
    ).toThrow(expected);
  });
});
