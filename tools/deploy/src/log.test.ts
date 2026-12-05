import { describe, expect, it } from "vite-plus/test";

import { annotationLog } from "./log.ts";

describe("annotationLog", () => {
  it.each([
    { level: "warning", expected: "::warning::Coolify is 100%25 busy%0Aretrying" },
    { level: "error", expected: "::error::Coolify is 100%25 busy%0Aretrying" },
  ] as const)(
    "writes a $level as a workflow command with its message escaped",
    ({ level, expected }) => {
      const message = "Coolify is 100% busy\nretrying";
      const lines: string[] = [];

      annotationLog((line) => lines.push(line))[level](message);

      expect(lines).toEqual([expected]);
    },
  );
});
