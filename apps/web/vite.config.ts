import adapter from "@sveltejs/adapter-node";
import { sveltekit } from "@sveltejs/kit/vite";
import { defaultExclude, defineConfig, lazyPlugins } from "vite-plus";

import { runesModeFor } from "./svelte-runes";

// Import specifiers of the generated client and of openapi-fetch, its HTTP
// transport. The generated client is the workspace package `client_ts` in
// packages/client_ts; update these lines if it is renamed.
const generatedClientImports = [
  "client_ts",
  "client_ts/**",
  "**/packages/client_ts/**",
  "openapi-fetch",
  "openapi-fetch/**",
];
const infrastructureImports = ["#lib/infrastructure/**", "**/lib/infrastructure/**", "node:*"];

export default defineConfig({
  plugins: lazyPlugins(() => [
    sveltekit({
      compilerOptions: {
        runes: runesModeFor,
      },
      adapter: adapter(),
    }),
  ]),
  fmt: {
    // Oxfmt leaves `.svelte` files alone unless this is on; it then formats
    // them with its bundled prettier-plugin-svelte and the same options as
    // every other file.
    svelte: true,
  },
  lint: {
    // Oxlint reports its default rules as warnings, which `vp check` lets
    // pass; as errors they fail it, locally and in CI.
    categories: { correctness: "error" },
    // dependency-cruiser (.dependency-cruiser.js) owns the import rules, but
    // the Svelte compiler erases type-only imports before it reads a
    // `.svelte` file. These overrides repeat its rules for `.svelte` files so
    // a type-only import is caught too; keep both lists in step.
    overrides: [
      {
        files: ["src/**/*.svelte"],
        rules: {
          "no-restricted-imports": [
            "error",
            {
              patterns: [
                {
                  group: generatedClientImports,
                  message: "Only src/lib/api imports the generated client.",
                },
              ],
            },
          ],
        },
      },
      {
        files: ["src/routes/**/*.svelte"],
        rules: {
          "no-restricted-imports": [
            "error",
            {
              patterns: [
                {
                  group: generatedClientImports,
                  message: "Only src/lib/api imports the generated client.",
                },
                {
                  group: infrastructureImports,
                  message: "Routes never import infrastructure directly; go through src/lib/api.",
                },
              ],
            },
          ],
        },
      },
    ],
    options: {
      typeAware: true,
      typeCheck: true,
    },
  },
  run: {
    tasks: {
      // Unused files, exports, types and dependencies, and duplicated code.
      fallow: "fallow --only dead-code,dupes --fail-on-issues",
      // Dependency direction rules from .dependency-cruiser.js.
      depcruise: "depcruise src",
      // Types and Svelte compiler warnings in `.svelte` files, which `vp
      // check` does not see, plus the `.ts` files they import. `--tsgo` runs
      // TypeScript 7 from the `@typescript/native` alias, since `typescript`
      // stays on 6 for SvelteKit.
      "svelte-check": "svelte-check --tsgo --fail-on-warnings",
      // Playwright smoke tests in e2e/, against a fresh production build.
      // Not cached: the result depends on the browser and the running app,
      // which Vite Task cannot fingerprint.
      e2e: { command: "playwright test", cache: false },
    },
  },
  test: {
    // Playwright runs e2e/ through `vp run e2e`.
    exclude: [...defaultExclude, "e2e/**"],
    // A stray `it.only` would skip every other test in its file. Vitest
    // fails on it only in CI by default; this fails the pre-push gate too,
    // like `forbidOnly` in playwright.config.ts.
    allowOnly: false,
  },
});
