# 0013. Vite+ is the TypeScript toolchain

Date: 2026-12-03 · Status: Accepted

## Context

The web app needs formatting, linting, type checking, tests and a build.

## Decision

Vite+ is the toolchain. `vp check` runs Oxfmt, Oxlint and the type check in one pass; `vp test` runs Vitest; `vp build` builds with Rolldown. Settings for all of them live in each package's `vite.config.ts`. fallow adds dead-code and duplication checks, and `svelte-check` covers types inside `.svelte` files.

## Consequences

- One tool and one config file per package. Oxfmt's own Svelte support formats `.svelte` files rather than Prettier with its Svelte plugin, which would be a second formatter with a config outside `vite.config.ts`; unused code is caught by TypeScript's `noUnusedLocals` and `noUnusedParameters` rather than a second linter (#20).
- `vp check` alone does not cover types inside `.svelte` files, hence `svelte-check` (#7, #20).
- Lint severity is set in the config rather than with a CI-only flag, so a local `vp check` fails where CI does (#20).
- SvelteKit needs TypeScript's JavaScript compiler API, which TypeScript 7 no longer ships, so `typescript` stays on 6 beside TypeScript 7 (#7, [ADR 0030](0030-typescript-6-and-7-side-by-side.md)).
- Vite+'s own staged-file hooks are not used ([ADR 0016](0016-lefthook-is-the-only-hook-manager.md)).
