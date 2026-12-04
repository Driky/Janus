// Dependency direction rules for the web app. Run with `vp run depcruise`.
//
// "Infrastructure" is whatever talks to the outside world: the generated
// TypeScript client and openapi-fetch (the HTTP transport behind it), Node.js
// built-in modules, and src/lib/infrastructure for any other adapter. Routes
// reach the server through src/lib/api only.
//
// Paths below are resolved paths, so an import is caught whether it is
// written as `#lib/...`, as a relative path or as a package name.
//
// The Svelte compiler erases type-only imports before dependency-cruiser
// reads a `.svelte` file, so those are checked by the `no-restricted-imports`
// overrides in vite.config.ts instead.

const domain = "^src/lib/domain/";
const api = "^src/lib/api/";
const routes = "^src/routes/";
const testFile = "\\.(test|spec)\\.ts$";

// `packages/client_ts` is linked into node_modules by the pnpm workspace;
// dependency-cruiser follows the link to the real path outside apps/web.
const generatedClient = ["(^|/)packages/client_ts/", "(^|/)node_modules/openapi-fetch/"];
const infrastructure = ["^src/lib/infrastructure/", ...generatedClient];

// Packages a domain test may use besides the domain itself.
const testTools = "(^|/)node_modules/(vite-plus|fast-check)/";

// SvelteKit virtual modules and generated route types, which only Vite and
// TypeScript know how to resolve.
const sveltekitVirtualModules = ["^\\$app/", "^\\$env/", "^\\$service-worker$", "(^|/)\\$types$"];

/** @type {import('dependency-cruiser').IConfiguration} */
export default {
  forbidden: [
    {
      name: "domain-imports-only-domain",
      comment: "src/lib/domain is plain TypeScript and imports nothing outside itself.",
      severity: "error",
      from: { path: domain, pathNot: testFile },
      to: { pathNot: domain },
    },
    {
      name: "domain-tests-import-only-domain-and-test-tools",
      comment: "A domain test imports the domain, the test runner and fast-check, nothing else.",
      severity: "error",
      from: { path: `${domain}.*${testFile}` },
      to: { pathNot: [domain, testTools] },
    },
    {
      name: "only-api-imports-the-generated-client",
      comment:
        "Only src/lib/api imports the generated client or openapi-fetch; everything else goes through src/lib/api.",
      severity: "error",
      from: { path: "^src/", pathNot: api },
      to: { path: generatedClient },
    },
    {
      name: "routes-do-not-import-infrastructure",
      comment:
        "Routes never import infrastructure directly: they use src/lib/api for the server and src/lib/domain for rules.",
      severity: "error",
      from: { path: routes },
      to: { path: infrastructure },
    },
    {
      name: "routes-do-not-import-node-builtins",
      comment:
        "Routes never import Node.js built-in modules: input and output belong in an adapter.",
      severity: "error",
      from: { path: routes },
      to: { dependencyTypes: ["core"] },
    },
    {
      name: "imports-resolve",
      comment:
        "Every import must resolve, otherwise the rules above cannot see where it points (for example `$lib`, which SvelteKit 3 replaced with `#lib`).",
      severity: "error",
      from: { path: "^src/" },
      to: { couldNotResolve: true, pathNot: sveltekitVirtualModules },
    },
  ],
  options: {
    // Count `import type` too: a type-only import of the generated client is
    // still an import of it.
    tsPreCompilationDeps: true,
    doNotFollow: { path: ["node_modules", "(^|/)packages/"] },
    enhancedResolveOptions: {
      exportsFields: ["exports"],
      conditionNames: ["import", "types", "svelte", "default"],
    },
  },
};
