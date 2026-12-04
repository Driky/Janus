# apps/web

The SvelteKit web app in TypeScript, driven by Vite+. It talks to the server only through the generated TypeScript client in `packages/client_ts`.

Run `vp dev`, `vp test`, `vp check`, `vp run fallow`, `vp run depcruise` and `vp build` from this folder; the setup steps are in the root [README](../../README.md#web-app-appsweb). Formatter, linter, test and task settings live in `vite.config.ts`, and the production build uses `adapter-node`. `svelte-runes.ts` holds the rule that turns on Svelte's runes mode for the app's own files, with fast-check properties in `svelte-runes.test.ts`.

| Folder                    | Content                                                                          |
| ------------------------- | -------------------------------------------------------------------------------- |
| `src/routes/`             | Pages and their tests; they never import infrastructure                          |
| `src/lib/domain/`         | Domain rules in plain TypeScript, importing nothing outside the folder           |
| `src/lib/api/`            | The only code that calls the server through the generated client                 |
| `src/lib/infrastructure/` | Not created yet: any other adapter to the outside world, such as browser storage |

## Code quality checks

- `vp run fallow` runs [fallow](https://docs.fallow.tools) for unused files, exports, types and dependencies, and for duplicated code. It fails on every finding. `.fallowrc.json` holds the duplication settings.
- `vp run depcruise` runs [dependency-cruiser](https://github.com/sverweij/dependency-cruiser) with the import rules in `.dependency-cruiser.js`. Infrastructure there means the generated client, `openapi-fetch`, `src/lib/infrastructure` and Node.js built-in modules.
- The Svelte compiler removes type-only imports from `.svelte` files before dependency-cruiser reads them, so the `lint.overrides` in `vite.config.ts` repeat the client and infrastructure rules for `.svelte` files, and `vp check` reports them.

See [Stack](../../docs/design.md#stack), [Code quality](../../docs/design.md#code-quality) and [Web app](../../docs/design.md#web-app).
