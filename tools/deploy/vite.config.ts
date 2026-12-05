import { defineConfig } from "vite-plus";

export default defineConfig({
  fmt: {},
  lint: {
    // Oxlint reports its default rules as warnings, which `vp check` lets
    // pass; as errors they fail it, as in apps/web.
    categories: { correctness: "error" },
    options: {
      typeAware: true,
      typeCheck: true,
    },
  },
  test: {
    // A stray `it.only` would skip every other test in its file; as in
    // apps/web, it fails the gate.
    allowOnly: false,
  },
});
