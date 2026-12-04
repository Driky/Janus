import { defineConfig } from "vite-plus";

export default defineConfig({
  fmt: {},
  lint: {
    options: {
      typeAware: true,
      typeCheck: true,
    },
  },
  run: {
    tasks: {
      // Regenerates src/openapi.ts from api/openapi.json, then formats it so
      // `vp check` passes on it. Never cached: the spec lives outside this
      // package, and a stale replay would hide contract drift.
      generate: {
        command: [
          "openapi-typescript ../../api/openapi.json --output src/openapi.ts",
          "vp fmt src/openapi.ts",
        ],
        cache: false,
      },
    },
  },
});
