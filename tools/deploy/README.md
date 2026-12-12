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
| `src/retry.ts`                    | Which errors a read retries, and for how long                         |
| `src/main.ts`                     | The command line                                                      |

## Services

`src/services.ts` is the one place that lists them:

| Service        | Coolify application UUID   | Stage | Paths                                                                                           | Health checked |
| -------------- | -------------------------- | ----- | ----------------------------------------------------------------------------------------------- | -------------- |
| `janus-server` | `sqy3fmtalnscys20xexklprd` | 1     | `apps/server/**`, `api/openapi.json`                                                            | yes            |
| `janus-bot`    | `rpyhbepkymqemklrp1eeuz37` | 2     | `apps/bot/**`, `packages/client_ex/**`                                                          | yes            |
| `janus-web`    | `1nrrcqhem1srnlrdfz5x2kem` | 2     | `apps/web/**`, `packages/client_ts/**`, `package.json`, `pnpm-lock.yaml`, `pnpm-workspace.yaml` | yes            |

A service deploys when a file changed since its last deploy matches one of its paths. The paths are globs from the repository root; `**` matches any depth, files whose names start with a dot included (`apps/server/.dockerignore` is a build input).

- **Server:** Coolify builds `apps/server` alone (its base directory), and the image only takes `mix.exs`, `mix.lock`, `config/`, `lib/` and `priv/` from it; the Erlang and Elixir versions are pinned in its Dockerfile, not read from `mise.toml`. `api/openapi.json` is generated from the server, so a change to it means the server's API changed.
- **Bot:** its resource builds `apps/bot/Dockerfile` from the repository root, and `apps/bot/Dockerfile.dockerignore` lets in the bot's `mix.exs`, `mix.lock`, `config/`, `lib/` and health check script, and `packages/client_ex`'s `mix.exs` and `lib/`, since the bot depends on the client by path.
- **Web app:** built from the repository root; `apps/web/Dockerfile.dockerignore` lets in the root `package.json`, `pnpm-lock.yaml` and `pnpm-workspace.yaml`, the web app's files and `packages/client_ts`.

Each service watches whole folders rather than a copy of its image's allowlist. A change to a test or a README then redeploys it, which is harmless (a minute of build), while a copy of each `.dockerignore` here would drift from it. `mise.toml`, `.github/`, `docs/`, `lefthook.yml`, `tools/` and the root READMEs deploy nothing.

The same patterns are each resource's **Watch paths** setting in Coolify, in Coolify's format (one per line), which `watch-paths` prints. There they only document the paths, since Coolify's auto deploy, their one user, is off; a release warns when a resource's setting differs from the table.

## The record of what is deployed

Each release records every deploy it starts as a [GitHub deployment](https://docs.github.com/en/rest/deployments/deployments) in the `production` environment, with the task `deploy:<service>` (for example `deploy:janus-server`). Its ref is `main`, not the released commit, since an environment whose deployment branches are limited to `main` refuses a deployment of a bare commit; GitHub resolves the ref to a commit when it creates the deployment, and the release checks that this commit is the one it releases. It sets the deployment's status to `in_progress` before Coolify starts, then to `success` or `failure`, each with a link to the workflow run. The status written after the deploy is the record: a refused `in_progress` status alone is only a warning. The repository's Deployments page lists them.

A deployment can also end as `error`, with a description saying why, when its record cannot say that the released commit was deployed:

- GitHub created it for another commit, since main moved on between the check before the stage and its creation. That proves main moved on before Coolify cloned it, so the service is not deployed and the release stops there (see [How a release runs](#how-a-release-runs)).
- Another service of the same stage saw main move on that way before this one's deploy started, so this one is not deployed either.
- Main moved on while the service deployed, or could not be read once it finished (see [How a release runs](#how-a-release-runs)): Coolify may have shipped the newer commit.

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
- **Re-running a failed run** retries the same plan, as long as main still points at its commit. Once main moved on, the re-run stops at the check before the first stage, with a warning, and the newer run's release deploys.
- **A failed record write** (GitHub refused the deployment's creation or the status written after the deploy with an error status such as 403 or 422, or did not answer): the deploy goes on, and the record lags behind, so the next release deploys that service once more. Since a run that only warns stays green, the release reports it in two places, once per service: as a warning annotation, and as a line in the job summary naming the service, GitHub's status code (or that it did not answer) and that the next release deploys it again. A deployment GitHub created for another commit is not a failed write: it stops the release (see [How a release runs](#how-a-release-runs)). A record that is never written redeploys the service on every release, so such a line needs fixing, not ignoring. A failure to read the records, or an answer that is not a list, stops the release before anything is deployed.

## How a release runs

1. It reads the records and prints the plan, and adds it to the job summary as a table. With nothing to deploy it says so and exits.
2. Before each stage it checks that `main` on GitHub still points at the commit being released. Coolify deploys the tip of the branch it tracks when it clones; it cannot be given a commit, since it records every commit as `HEAD` (it does not support SHA-256 IDs). After a newer push, a deploy would ship commits whose checks have not passed, so the release stops there with a warning and succeeds: the newer push's run deploys them, and the records still lag, so nothing is lost. When main cannot be read (after the retries below), the release fails there, and the log lists the stages it skipped.
3. For each service of the stage, side by side:
   - It creates the service's GitHub deployment of `main` (see [The record of what is deployed](#the-record-of-what-is-deployed)). When GitHub resolves `main` to another commit than the released one, main moved on since the check before the stage, and Coolify, which clones later, would ship it: the service is not deployed, its deployment ends as `error`, and a warning and a job summary line say so. The release then stops as in step 2: the later stages are skipped, and it succeeds unless a deploy that had already started failed. The other service of the stage is not deployed either if its deploy has not started yet, even when its own deployment named the released commit a moment earlier: main only moves forward, so its Coolify would clone the newer commit too. No deploy starts once any service of the release saw main move on; a deploy that had already started runs to its end, and the check after it (below) records what it may have shipped.
   - It reads the Coolify application and fails that service when it tracks another branch than `main`, since a deploy would ship that branch. It warns when its Watch paths differ from the table.
   - It starts a deploy with `POST /api/v1/deploy?uuid=<uuid>&force=true`. Force is required: with SHA-256 commits Coolify tags every image `:HEAD`, so without it Coolify would find the previous image and run the old code again. (Coolify 4.7.10 takes this endpoint as POST only.) An answer without a deployment UUID, or an error status (429 means its queue is full), fails the service.
   - It reads `GET /api/v1/deployments/<uuid>` every 5 seconds until the deployment is `finished`; `failed`, `cancelled-by-user` and `skipped` fail it, and so does taking more than 25 minutes. It prints the deployment's page in the Coolify dashboard, never its build log, which may show secrets the build printed.
   - Coolify finishes a rolling update only once the new container passes its health check, and keeps the old container otherwise. For a health-checked service the release then reads the application until its status is `running:healthy`.
   - A service without a health check (none today; the bot had none before its command health check, `janus-bot-healthcheck`) never gets past `running:unknown`, and Coolify refreshes an application's status from a periodic container check, so the first read after the deploy can still describe the old container. The release therefore waits for the first `running` status, any status before it being possibly the old container on its way out, and then requires `running` on every read for 2 minutes (`UNCHECKED_RUNNING_WINDOW_MS` in `src/deploy-service.ts`, longer than Coolify's refresh), so the last reads describe the new container. Any other status within those 2 minutes fails the service at once: the new container stopped.
   - Either wait lasts at most 5 minutes from the deployment's end, which covers the 2 minutes plus 3 to start.
   - After a successful deploy it reads `main` again. Coolify clones the branch when the queued deployment starts, which can be seconds or, behind a busy build queue, minutes after the check before the stage. When main moved on meanwhile, or cannot be read, the service may run a newer commit whose checks have not passed: its deployment ends as `error`, with a warning and a job summary line, so its record lags and the newer push's run deploys it again. The release still succeeds, as when main moved before a stage. This narrows the window rather than closing it: a commit pushed after Coolify cloned and before the read is caught, but nothing undoes the newer commit while it runs, until the newer run deploys or its CI fails and the next green push redeploys. The check before each stage remains the main guard.
   - A read of the deployment or of the application while waiting that gets no answer (network error, no answer within 30 seconds) or a server error (5xx) is retried with a warning until that wait's timeout. The read of main before a stage and the first read of a service's application, before its deploy, retry the same errors every poll interval for up to a minute (`TRANSIENT_RETRY_BUDGET_MS` in `src/retry.ts`). Any other error status, such as 401, 403 or 404, fails at once. The request that starts a deploy is never repeated, since a repeat could queue a second build: any error on it fails the service. The read of main after a deploy is not retried; when it fails, the deployment ends as `error`, as described above.
4. A failure in stage 1 stops the release: the later stages are not attempted, and the log says so. In stage 2 both services run to the end, each gets its own record, and the release fails if either failed.

The exit code is 0 when every planned service deployed, or when main moved on (before a stage, before a deploy started or during one) and no deploy failed, and 1 otherwise. A command line the tool cannot read (an unknown command or option, an option without its value, an empty `--base`, a timing option that is not a positive number, an unknown service, or `deploy-service` without exactly one service) exits with 2 and prints the usage. Errors and warnings are GitHub Actions annotations, so the run's summary lists them.

## Commands

Run them from the repository root with the Node.js that Vite+ selects (`node --version` should report 26).

```bash
node tools/deploy/src/main.ts plan --base "$(git merge-base HEAD origin/main)"
```

Prints which services a release of HEAD would deploy, and in which stages, diffing every service against the given commit. It deploys and records nothing, and needs no token. CI's `deploy` job runs it on every pull request as the release's dry run, computing the merge base on its own line first, since a failing `git merge-base` inside the argument would pass an empty base; the tool refuses an empty one too. Without `--base` it diffs against the records instead, which needs `GITHUB_TOKEN` (any token that can read the repository's deployments) and `GITHUB_REPOSITORY` (`Driky/Janus`).

```bash
node tools/deploy/src/main.ts release
```

The release, as described above. CI's `release` job runs it; it is not meant to run by hand.

```bash
COOLIFY_TOKEN=... node tools/deploy/src/main.ts deploy-service janus-web
```

Deploys one service now, the way to deploy by hand: the same branch check, forced deploy, wait and health check as a release, without a plan or a record. Its record then lags, so the next release deploys the service again if its paths changed since its last recorded deploy. `--branch <branch>` deploys a resource that tracks another branch (the default is `main`), for example `--branch integration` while the resources still track it. Never deploy from the Coolify dashboard without force: it would find the `:HEAD` image and redeploy the old code.

Behind an HTTPS proxy, also set `NODE_USE_ENV_PROXY=1`: Node.js's `fetch` ignores `HTTPS_PROXY` otherwise, and the requests fail or reach the wrong place. CI needs nothing.

```bash
node tools/deploy/src/main.ts watch-paths janus-server
```

Prints the service's paths one per line, as Coolify's Watch paths setting takes them.

`release` and `deploy-service` also take `--poll-interval <seconds>` (default 5), `--deployment-timeout <minutes>` (default 25) and `--health-timeout <minutes>` (default 5; below 2, a service without a health check always fails, since it cannot keep running for its window).

Every request, to Coolify and to GitHub, sends the User-Agent `janus-deploy`: GitHub's API refuses a request without one, and Cloudflare in front of Coolify refuses some clients' own (error 1010).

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

1. Before `integration` goes to `main`, the bot's own deploy work, which brings its Dockerfile (`apps/bot/Dockerfile`, built from the repository root), is merged into `integration`, and the `janus-bot` resource runs healthy in Coolify. The bot is in the services table, so a release before that fails at stage 2, and keeps failing on every later push, since the bot never gets a successful record. Check it with `GET /api/v1/applications/rpyhbepkymqemklrp1eeuz37`: `status` must be `running:healthy`.
2. Verify that the API token variables are present on each resource, names and flags only, never values: `janus-server` has `BOT_API_TOKEN` and `WEB_API_TOKEN`; `janus-web` and `janus-bot` have `SERVER_API_TOKEN`, available at runtime only (not at buildtime); `janus-bot` also has `DISCORD_BOT_TOKEN`, runtime only. A new server without its two refuses to start, and stage 1 fails (safely: the old container keeps serving). With a token that has the `read` ability, this lists each variable's name and its runtime and buildtime flags, one per line, and nothing else:

   ```bash
   curl -s -H "Authorization: Bearer $COOLIFY_TOKEN" https://coolify.driky.lol/api/v1/applications/<uuid>/envs \
     | jq -r '.[] | select(.is_preview | not) | [.key, .is_runtime, .is_buildtime] | @tsv'
   ```

   (`<uuid>` is the service's Coolify application UUID from the table above.)

3. Right before merging, switch each Coolify resource's branch to `main` (from `integration`, or whichever branch it tracks then). A release refuses to deploy a resource that tracks another branch, so a resource left on another branch fails its service with a message saying so.
4. Merge into main, then follow the `release` job in the workflow run.
5. The plan should list all three services as `deploy`, with the reason `no previous deploy recorded`: stage 1 `janus-server`, stage 2 `janus-bot` and `janus-web`.
6. Afterwards:
   - The repository's Deployments page (or the `production` environment) shows a successful deployment per service, `deploy:janus-server`, `deploy:janus-bot` and `deploy:janus-web`, with the ref `main` and the merged commit. None ends as `error`, and the job summary lists no record that was not written. A line there with 403 or 422 means GitHub refused the record (the job's token, or the environment's rules): fix it before the next push, or every release redeploys that service.
   - `https://janus-api.driky.lol/health` answers `200` with `{"status":"ok"}`, and `https://janus.driky.lol/health` answers `200` with `ok`.
   - The bot's resource in Coolify is running, and `/ping` in the test guild answers `Up`.
7. The next push to main should deploy only the services whose paths it changes; a push that changes only `docs/` deploys nothing.

A release always deploys the server first. A change that tightens what the server accepts (a new required header or field) must reach the clients first, so it ships in two pushes to `main`: the clients' change, then the server's (Order in [`docs/design.md`](../../docs/design.md#deployment)).
