import { describe, expect, it } from "vite-plus/test";

import { requestJson, USER_AGENT } from "./http.ts";

describe("requestJson", () => {
  // GitHub's API refuses a request without one, and Cloudflare in front of
  // Coolify refuses some clients' own (error 1010).
  it("sends the tool's User-Agent", async () => {
    const url = "https://api.example.com/things";
    const agents: (string | null)[] = [];
    const fetchFn: typeof fetch = async (_input, init) => {
      agents.push(new Headers(init?.headers).get("user-agent"));
      return new Response("{}");
    };

    await requestJson(fetchFn, url, { method: "GET", headers: { accept: "application/json" } });

    expect(agents).toEqual([USER_AGENT]);
  });
});

describe("USER_AGENT", () => {
  it("names the tool", () => {
    expect(USER_AGENT).toBe("janus-deploy");
  });
});
