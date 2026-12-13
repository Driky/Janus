# 0030. Keep TypeScript 6 as `typescript` and install TypeScript 7 beside it

Date: 2026-12-04 · Status: Accepted

## Context

TypeScript 7 is the native compiler and no longer ships the JavaScript compiler API, which SvelteKit needs: SvelteKit refuses TypeScript 7 (commit ba060d2c). The first design named TypeScript 7.0.2 alone, and the epic-wide review corrected it to the setup actually in use (#135, #20).

## Decision

`typescript` stays on 6.0.3; 7.0.2 is installed from the pnpm catalog as `@typescript/native` (an alias of `typescript@7.0.2`) for `svelte-check --tsgo`, and `vp check` type-checks with Vite+'s own TypeScript 7 checker (#20).

## Consequences

- Two TypeScript versions are pinned and move separately.
- `svelte-check` must run with `--tsgo`; it refuses to run when the alias is missing, which shows TypeScript 7 is really used (#20).
- fallow lists `@typescript/native` in `ignoreDependencies`, since svelte-check loads it by name and fallow sees it as unused (#20).
- Packages that ask for TypeScript 5 run on the catalog's 6: openapi-typescript does (commit 208b5a23).
