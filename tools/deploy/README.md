# tools/deploy

Releases main to production. On a push to main that passed every check, CI's `release` job (in [`.github/workflows/ci.yml`](../../.github/workflows/ci.yml)) runs this tool, which deploys through Coolify the services whose files changed since each one's last deploy: the server first, then the bot and the web app side by side, so a new API is live before any client uses it. Coolify's own auto deploy stays off on every resource, since it would deploy every push before CI passed.

It is a small TypeScript package of the pnpm workspace with no runtime dependency (Node.js's own `fetch`, `child_process` and `path`). Node.js 26 runs the sources as they are, stripping the types, so there is no build step; the sources therefore use only TypeScript syntax that stripping can erase (no enums, namespaces or parameter properties), which `erasableSyntaxOnly` in `tsconfig.json` enforces. From this folder, `vp test` runs the tests and `vp check` the format, lint and type checks; the pre-push gate and CI's `deploy` job run both (the `deploy` group in [`lefthook.yml`](../../lefthook.yml)), together with actionlint on the workflows.

| File                              | Holds                                                                 |
| --------------------------------- | --------------------------------------------------------------------- |
| `src/services.ts`                 | The services table, the Coolify URL and the branch releases come from |
| `src/plan.ts`                     | Which services deploy and in which stages, from git and the records   |
| `src/release.ts`                  | The release: records, plan, stages, GitHub deployment records         |
| `src/deploy-service.ts`           | One deploy through Coolify: branch check, trigger, wait, health       |
| `src/coolify.ts`, `src/github.ts` | The few API calls each needs                                          |
| `src/git.ts`                      | The git commands, run without a shell                                 |
| `src/main.ts`                     | The command line                                                      |

## Services

`src/services.ts` is the one place that lists them:

| Service        | Coolify application UUID   | Stage | Paths                                                                                           | Health checked                             |
| -------------- | -------------------------- | ----- | ----------------------------------------------------------------------------------------------- | ------------------------------------------ |
| `janus-server` | `sqy3fmtalnscys20xexklprd` | 1     | `apps/server/**`, `api/openapi.json`                                                            | yes                                        |
| `janus-bot`    | `rpyhbepkymqemklrp1eeuz37` | 2     | `apps/bot/**`, `packages/client_ex/**`                                                          | no: its Coolify health check is turned off |
| `janus-web`    | `1nrrcqhem1srnlrdfz5x2kem` | 2     | `apps/web/**`, `packages/client_ts/**`, `package.json`, `pnpm-lock.yaml`, `pnpm-workspace.yaml` | yes                                        |

A service deploys when a file changed since its last deploy matches one of its paths. The paths are globs from the repository root; `**` matches any depth, files whose names start with a dot included (`apps/server/.dockerignore` is a build input).

- **Server:** Coolify builds `apps/server` alone (its base directory), and the image only takes `mix.exs`, `mix.lock`, `config/`, `lib/` and `priv/` from it; the Erlang and Elixir versions are pinned in its Dockerfile, not read from `mise.toml`. `api/openapi.json` is generated from the server, so a change to it means the server's API changed.
- **Bot:** its resource builds `apps/bot/Dockerfile` from the repository root, and the bot depends on `packages/client_ex` by path.
- **Web app:** built from the repository root; `apps/web/Dockerfile.dockerignore` lets in the root `package.json`, `pnpm-lock.yaml` and `pnpm-workspace.yaml`, the web app's files and `packages/client_ts`.

Each service watches whole folders rather than a copy of its image's allowlist. A change to a test or a README then redeploys it, which is harmless (a minute of build), while a copy of each `.dockerignore` here would drift from it. `mise.toml`, `.github/`, `docs/`, `lefthook.yml`, `tools/` and the root READMEs deploy nothing.

The same patterns are each resource's **Watch paths** setting in Coolify, in Coolify's format (one per line), which `watch-paths` prints. There they only document the paths, since Coolify's auto deploy, their one user, is off; a release warns when a resource's setting differs from the table.

## The record of what is deployed

Each release records every deploy it starts as a [GitHub deployment](https://docs.github.com/en/rest/deployments/deployments) in the `production` environment, with the task `deploy:<service>` (for example `deploy:janus-server`) and the released commit as its ref. It sets the deployment's status to `in_progress` before Coolify starts, then to `success` or `failure`, each with a link to the workflow run. The repository's Deployments page lists them.

A service was last deployed from the commit of its newest deployment that has a `success` status anywhere in its statuses (a later `inactive` status does not undo it). Only the newest 100 deployments of each service are read: one that failed 100 times in a row counts as never deployed and deploys again. The commit IDs are SHA-256, 64 hex characters, like every commit in this repository.

For each service, a release compares that commit with the commit being released:

| Last deployed commit                                                                   | Decision                                                                                                                  |
| -------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------- |
| None recorded                                                                          | Deploy                                                                                                                    |
| The released commit                                                                    | Skip: already deployed                                                                                                    |
| A descendant of the released commit (an older run re-run after a newer release)        | Skip: a release never rolls back                                                                                          |
| Missing from the clone, or not an ancestor of the released commit (main was rewritten) | Deploy                                                                                                                    |
| An ancestor                                                                            | Deploy when a file changed between the two (`git diff --name-only --no-renames`) matches one of its paths, otherwise skip |

`--no-renames` counts a moved file under both its old and its new path, so moving a file out of a service's folder deploys that service too.

The record, not the push's `before` commit, is what a release diffs against, so nothing is forgotten:

- **A failed deploy:** the service's record stays on its previous commit, and the next green push to main deploys it again, whatever that push changes. When the server fails, the bot and the web app are not attempted and keep their old records, so the next release picks them up too.
- **A run that was cancelled, skipped or superseded:** GitHub keeps at most one pending run of the workflow on main, so a run can be replaced by a newer one before it starts. The newer release diffs against the records and deploys its changes too.
- **Re-running a failed run** retries the same plan.
- **A failed record write** (GitHub unavailable): the deploy goes on, with a warning, and the record lags behind, so the next release deploys that service once more. A failure to read the records stops the release before anything is deployed.

## How a release runs

1. It reads the records and prints the plan, and adds it to the job summary as a table. With nothing to deploy it says so and exits.
2. Before each stage it checks that `main` on GitHub still points at the commit being released. Coolify deploys the tip of the branch it tracks when it clones; it cannot be given a commit, since it records every commit as `HEAD` (it does not support SHA-256 IDs). After a newer push, a deploy would ship commits whose checks have not passed, so the release stops there with a warning and succeeds: the newer push's run deploys them, and the records still lag, so nothing is lost.
3. For each service of the stage, side by side:
   - It reads the Coolify application and fails that service when it tracks another branch than `main`, since a deploy would ship that branch. It warns when its Watch paths differ from the table.
   - It starts a deploy with `POST /api/v1/deploy?uuid=<uuid>&force=true`. Force is required: with SHA-256 commits Coolify tags every image `:HEAD`, so without it Coolify would find the previous image and run the old code again. (Coolify 4.7.10 takes this endpoint as POST only.) An answer without a deployment UUID, or an error status (429 means its queue is full), fails the service.
   - It reads `GET /api/v1/deployments/<uuid>` every 5 seconds until the deployment is `finished`; `failed`, `cancelled-by-user` and `skipped` fail it, and so does taking more than 25 minutes. It prints the deployment's page in the Coolify dashboard, never its build log, which may show secrets the build printed.
   - Coolify finishes a rolling update only once the new container passes its health check, and keeps the old container otherwise. The release then reads the application until its status is `running:healthy`, or any `running` status for a service without a health check, for up to 3 minutes.
   - A read that gets no answer (network error, no answer within 30 seconds) or a server error (5xx) is retried with a warning until the timeout; any other error status, such as 401, 403 or 404, fails the service at once.
4. A failure in stage 1 stops the release: the later stages are not attempted, and the log says so. In stage 2 both services run to the end, each gets its own record, and the release fails if either failed.

The exit code is 0 when every planned service deployed, or when the release stopped because main moved on, and 1 otherwise. Errors and warnings are GitHub Actions annotations, so the run's summary lists them.

## Commands

Run them from the repository root with the Node.js that Vite+ selects (`node --version` should report 26).

```bash
node tools/deploy/src/main.ts plan --base "$(git merge-base HEAD origin/main)"
```

Prints which services a release of HEAD would deploy, and in which stages, diffing every service against the given commit. It deploys and records nothing, and needs no token. CI's `deploy` job runs it on every branch as the release's dry run. Without `--base` it diffs against the records instead, which needs `GITHUB_TOKEN` (any token that can read the repository's deployments) and `GITHUB_REPOSITORY` (`Driky/Janus`).

```bash
node tools/deploy/src/main.ts release
```

The release, as described above. CI's `release` job runs it; it is not meant to run by hand.

```bash
COOLIFY_TOKEN=... node tools/deploy/src/main.ts deploy-service janus-web
```

Deploys one service now, the way to deploy by hand: the same branch check, forced deploy, wait and health check as a release, without a plan or a record. Its record then lags, so the next release deploys the service again if its paths changed since its last recorded deploy. `--branch <branch>` deploys a resource that tracks another branch (the default is `main`), for example `--branch integration` while the resources still track it. Never deploy from the Coolify dashboard without force: it would find the `:HEAD` image and redeploy the old code.

```bash
node tools/deploy/src/main.ts watch-paths janus-server
```

Prints the service's paths one per line, as Coolify's Watch paths setting takes them.

`release` and `deploy-service` also take `--poll-interval <seconds>` (default 5), `--deployment-timeout <minutes>` (default 25) and `--health-timeout <minutes>` (default 3).

### Environment variables

| Variable                             | Used by                            | Holds                                                                                                  |
| ------------------------------------ | ---------------------------------- | ------------------------------------------------------------------------------------------------------ |
| `COOLIFY_TOKEN`                      | `release`, `deploy-service`        | A Coolify API token (see [Setting it up](#setting-it-up)); CI passes the `COOLIFY_DEPLOY_TOKEN` secret |
| `GITHUB_TOKEN`                       | `release`, `plan` without `--base` | A token that can read and write the repository's deployments; CI passes the job's own token            |
| `GITHUB_REPOSITORY`                  | `release`, `plan` without `--base` | `owner/name`; set by GitHub Actions                                                                    |
| `GITHUB_SHA`                         | `release`                          | The commit being released; set by GitHub Actions                                                       |
| `GITHUB_SERVER_URL`, `GITHUB_RUN_ID` | `release`                          | The workflow run's address, linked from each record; set by GitHub Actions                             |
| `GITHUB_API_URL`                     | `release`, `plan`                  | Optional; set by GitHub Actions, `https://api.github.com` otherwise                                    |
| `GITHUB_STEP_SUMMARY`                | `release`, `plan`                  | Optional; set by GitHub Actions, the job summary the plan is added to                                  |

A missing or empty required variable stops the command before any request, with a message naming it. No message ever shows a token.

## Setting it up

Done once, by the repository's owner:

1. In Coolify, create an API token (Keys & Tokens, API tokens) with the abilities `deploy` and `read`, limited to the project `janus` and its environment `production`. `read` is needed to read the deployments and the applications' status; it does not include `read:sensitive`, so the token cannot read the resources' environment variables.
2. In the repository's settings on GitHub, create the environment `production` (Environments), with its deployment branches limited to `main`, so no other branch's workflow can use its secret.
3. Add the Coolify token to that environment as the secret `COOLIFY_DEPLOY_TOKEN`.
4. Optionally, add the `deploy` check to main's required status checks, next to `server`, `bot` and `web`.
5. In each Coolify resource, set Watch paths to the output of `watch-paths` for its service, and leave auto deploy off.

## First release

The first push to main that passes CI releases all three services. Checklist:

1. Right before merging, switch each Coolify resource's branch from `integration` to `main`. A release refuses to deploy a resource that tracks another branch, so a resource left on `integration` fails its service with a message saying so.
2. Merge into main, then follow the `release` job in the workflow run.
3. The plan should list all three services as `deploy`, with the reason `no previous deploy recorded`: stage 1 `janus-server`, stage 2 `janus-bot` and `janus-web`.
4. Afterwards:
   - The repository's Deployments page (or the `production` environment) shows a successful deployment per service, `deploy:janus-server`, `deploy:janus-bot` and `deploy:janus-web`, on the merged commit.
   - `https://janus-api.driky.lol/health` answers `200` with `{"status":"ok"}`, and `https://janus.driky.lol/health` answers `200` with `ok`.
   - The bot's resource in Coolify is running, and `/ping` in the test guild answers `Up`.
5. The next push to main should deploy only the services whose paths it changes; a push that changes only `docs/` deploys nothing.
