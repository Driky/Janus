# apps/web

The SvelteKit web app in TypeScript, driven by Vite+. It talks to the server only through the generated TypeScript client in `packages/client_ts`.

Run `vp dev`, `vp test`, `vp check` and `vp build` from this folder; the setup steps are in the root [README](../../README.md#web-app-appsweb). Formatter, linter and test settings live in `vite.config.ts`, and the production build uses `adapter-node`.

| Folder            | Content                                                                |
| ----------------- | ---------------------------------------------------------------------- |
| `src/routes/`     | Pages and their tests                                                  |
| `src/lib/domain/` | Domain rules in plain TypeScript, importing nothing outside the folder |
| `src/lib/api/`    | The only code that calls the server through the generated client       |

See [Stack](../../docs/design.md#stack) and [Web app](../../docs/design.md#web-app).
