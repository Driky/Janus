import { describe, expect, it } from "vite-plus/test";

import { watchPathsText, type Service } from "./services.ts";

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
