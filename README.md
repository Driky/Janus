# Janus

A Discord bot and a web app that let a group of friends plan an event together: find a date, see who is coming, split the preparation, and settle who owes whom. The full design is in [docs/design.md](docs/design.md); [docs/slicing.md](docs/slicing.md) explains how the work is cut into issues.

## Repository layout

```
apps/
  server/        Phoenix app, one context per bounded context
  bot/           Discord bot release
  web/           SvelteKit app
api/
  openapi.json   generated, committed
packages/
  client_ex/     generated Elixir client
  client_ts/     generated TypeScript client
tools/
  deploy/        release tool: deploys main through Coolify from CI
docs/            design, story slicing, and agent guidance the Elixir apps share
compose.yaml     local Postgres for development and tests
lefthook.yml     git hooks
mise.toml        pinned Erlang and Elixir
```

The Elixir apps are separate Mix projects linked by path dependencies. The TypeScript side uses pnpm workspaces driven by Vite+. The server's OpenAPI spec in `api/` is the only contract between the server and its two clients, and both clients in `packages/` are generated from it.

Each folder has a README saying what it holds. The three apps are scaffolded and each does its first job: the server answers `/health` and `/api/ping`, the web app's home page shows whether the server is up, and the bot connects to Discord and answers `/ping` with whether it reaches the server. The sections below set up, check and run each of them.

## Setup

### Prerequisites

- [Git](https://git-scm.com/)
- [mise](https://mise.jdx.dev/getting-started.html), which installs the pinned Erlang and Elixir from `mise.toml`. For example: `npm install -g @jdxcode/mise` or `brew install mise`
- [Docker](https://docs.docker.com/get-started/get-docker/) with the Compose plugin (`docker compose`), which runs the local Postgres

### Steps

1. Clone the repository and enter it:

   ```bash
   git clone https://github.com/Driky/Janus.git
   ```

   ```bash
   cd Janus
   ```

2. Trust the repository's `mise.toml`, then install Erlang/OTP 29.0.6 and Elixir 1.20.3:

   ```bash
   mise trust
   ```

   ```bash
   mise install
   ```

3. Check the toolchain:

   ```bash
   mise exec -- elixir --version
   ```

   It should report Elixir 1.20.3 compiled with Erlang/OTP 29.

   If Elixir also warns that the VM is running with latin1 name encoding, your shell has no UTF-8 locale (common in minimal containers). Set one, for example `export LANG=C.UTF-8`, and run the check again.

4. Start Postgres 19. It runs the same pinned image as production and CI, keeps its data in the `janus_pgdata` volume, and restarts with Docker, so you start it once and leave it running:

   ```bash
   docker compose up -d db
   ```

   Check that it is up:

   ```bash
   docker compose exec db psql -U postgres -c 'SELECT version();'
   ```

   It should report PostgreSQL 19.0. If the container is still starting, wait a few seconds, or start it with `docker compose up -d --wait db`, which returns once the healthcheck passes.

   The database listens on `127.0.0.1:5432`, user `postgres`, password `postgres` (local only, never used outside your machine). If another Postgres already uses port 5432, stop it first. `docker compose down` stops the container and keeps the data; `docker compose down -v` also deletes the volume.

   Every clone and git worktree of the repository uses this one Postgres, but each gets its own dev and test databases, so a migration on one branch never changes the schema another branch tests against, and two pushes at once do not race to set up one database. `apps/server/config/config.exs` names them after the checkout: `janus_dev_` or `janus_test_`, then the checkout folder's name (shortened) and a hash of its full path, for example `janus_test_janus_1a2b3c4d`. When `MIX_TEST_PARTITION` is set, for `mix test --partitions`, the test database's name ends with `_p` and the partition number. `mix ecto.create` creates them (see [Server](#server)). To list the databases:

   ```bash
   docker compose exec db psql -U postgres -l
   ```

   Before you delete a worktree, drop its databases from its `apps/server` folder with `mix ecto.drop` and `MIX_ENV=test mix ecto.drop`; otherwise they stay in the volume until you drop them by hand.

   Before the names carried the checkout, every checkout used `janus_dev` and `janus_test`. Nothing uses them any more, and their data is not copied to the new databases, so a checkout that had seed data starts empty: run `mix setup` again (see [Server](#server)). If the volume still holds the old databases, drop them:

   ```bash
   docker compose exec db dropdb -U postgres --if-exists janus_dev
   ```

   ```bash
   docker compose exec db dropdb -U postgres --if-exists janus_test
   ```

### Server

The Phoenix server lives in `apps/server`. Run these steps with Postgres up (step 4). The commands assume mise is activated in your shell; if it is not, prefix each `mix` command with `mise exec --`.

1. Enter the server app:

   ```bash
   cd apps/server
   ```

2. Install Hex and rebar, which Mix needs to fetch and build dependencies (once per Elixir install):

   ```bash
   mix local.hex --force
   ```

   ```bash
   mix local.rebar --force
   ```

3. Fetch the dependencies and create and migrate this checkout's dev database (see step 4 of [Steps](#steps) for its name):

   ```bash
   mix setup
   ```

4. Run the tests, unit and property-based. This creates and migrates this checkout's test database first:

   ```bash
   mix test
   ```

5. Check the formatting. It fails if any file differs from what `mix format` writes, and `mix format` fixes them:

   ```bash
   mix format --check-formatted
   ```

6. Check that `mix.lock` holds no entry that no dependency uses any more, such as one left behind by removing a dependency from `mix.exs`. It counts the dependencies of every environment and reads them from `deps/`, so fetch them first (step 3). `mix deps.unlock --unused` removes such entries:

   ```bash
   mix deps.unlock --check-unused
   ```

7. Lint with Credo in strict mode. The checks are set in `apps/server/.credo.exs`, and `mix credo explain` followed by the location Credo printed for an issue (`file:line:column`) tells why it matters:

   ```bash
   mix credo --strict
   ```

8. Check that the code compiles without warnings, in the test environment and in the production one the release is built in. Only the second fails when code calls a dependency that exists in dev and test only. `mix test --warnings-as-errors`, as CI runs it, also fails on a warning in a test file, a config file or a migration:

   ```bash
   MIX_ENV=test mix compile --warnings-as-errors
   ```

   ```bash
   MIX_ENV=prod mix compile --warnings-as-errors
   ```

9. Check types with Dialyzer. It runs in the test environment, like the tests. The first run builds the PLTs (the type information of Erlang, Elixir and the dependencies) into `_plts/`, which takes a few minutes; later runs reuse them and take seconds. A dependency change only updates the PLTs, and a new Erlang or Elixir version builds new ones. It fails on any warning:

   ```bash
   mix dialyzer
   ```

10. Regenerate the OpenAPI spec into `api/openapi.json`. Running it on an unchanged server leaves the file as it is. It does not touch the generated clients, so after changing an API route, controller operation or schema, run `mix api.gen` instead (see [API clients](#api-clients)):

   ```bash
   mix api.spec
   ```

11. Start the server on `http://localhost:4000`:

   ```bash
   mix phx.server
   ```

   From another terminal, check its health:

   ```bash
   curl -i http://localhost:4000/health
   ```

   It should answer `200 OK` with `{"status":"ok"}`. It answers `503 Service Unavailable` with `{"status":"unavailable"}` when the database does not respond.

   Then call the API. Every route under `/api` needs a client's API token; in development the server accepts the bot's and the web app's development tokens, so send one of them:

   ```bash
   curl -i -H "Authorization: Bearer dev-only-web-api-token-not-for-production" http://localhost:4000/api/ping
   ```

   It should answer `200 OK` with `{"message":"pong"}`. Without the token it answers `401 Unauthorized` with `{"errors":{"detail":"Unauthorized"}}`:

   ```bash
   curl -i http://localhost:4000/api/ping
   ```

   `/health` stays open: Coolify's health check sends no token. The server's [API tokens](apps/server/README.md#api-tokens) section explains `BOT_API_TOKEN` and `WEB_API_TOKEN`.

To build and run the production image, and for the settings Coolify deploys it with, see [Deployment](apps/server/README.md#deployment) in the server's README.

### Web app (`apps/web`)

The TypeScript workspace runs on Vite+ 1.9.0 (`vp`). The root `package.json` pins Node.js 26.14.0 and pnpm 12.26.0, and Vite+ downloads and selects both, so you do not install them yourself.

1. Install the Vite+ global CLI. It adds itself to your shell profile, so open a new terminal afterwards:

   ```bash
   curl -fsSL https://vite.plus | VP_VERSION=1.9.0 bash
   ```

2. From the repository root, check that Vite+ resolves the pinned versions:

   ```bash
   vp env current
   ```

   It should report Node.js 26.14.0 from `devEngines.runtime` and pnpm 12.26.0.

3. Install the JavaScript dependencies of the whole workspace:

   ```bash
   vp install
   ```

4. Enter the web app:

   ```bash
   cd apps/web
   ```

5. Start the development server, which serves the home page at http://localhost:5173:

   ```bash
   vp dev
   ```

   The home page shows the server status: on each visit, the web app's own server pings the Phoenix server's `/api/ping` through the generated client and shows `Up` with its answer (`pong`), or `Down` when the ping fails or takes more than 3 seconds. In development it pings `http://localhost:4000`, so start the Phoenix server first ([Server](#server), step 11) to see it up. To ping a server elsewhere, set `SERVER_BASE_URL` before `vp dev`, for example:

   ```bash
   export SERVER_BASE_URL=http://localhost:4123
   ```

   The web app sends the server its API token, `SERVER_API_TOKEN`, on the web app's server only. In development it defaults to `dev-only-web-api-token-not-for-production`, the token the development server accepts for the web app.

6. Run the tests, unit and property-based:

   ```bash
   vp test
   ```

7. Check formatting (`.svelte` files included), lint rules and the TypeScript types of `.ts` files. Lint findings are errors, not warnings. `vp check --fix` fixes formatting and the lint findings that have a safe fix:

   ```bash
   vp check
   ```

8. Check the TypeScript types inside `.svelte` files, and the `.ts` files they import, with svelte-check on TypeScript 7. Unused variables and parameters, and Svelte compiler warnings such as accessibility ones, fail it too:

   ```bash
   vp run svelte-check
   ```

9. Check for dead code and duplication with fallow. It fails on any unused file, export, type or dependency, and on any block of code repeated elsewhere (50 tokens over 5 lines or more; test files are not checked for duplication):

   ```bash
   vp run fallow
   ```

10. Check the import rules with dependency-cruiser. It fails when `src/lib/domain` imports anything outside itself, when code outside `src/lib/api` imports the generated client or `openapi-fetch`, when a route imports infrastructure (the generated client, `openapi-fetch`, `src/lib/infrastructure` or a Node.js built-in), or when an import does not resolve. Type-only imports inside `.svelte` files are checked by `vp check` instead, because the Svelte compiler removes them before dependency-cruiser sees them:

    ```bash
    vp run depcruise
    ```

11. Build the production server into `build/`. The build needs no `SERVER_BASE_URL` and no `SERVER_API_TOKEN`:

    ```bash
    vp build
    ```

12. Start the built app on http://localhost:3000. Outside development `SERVER_BASE_URL` and `SERVER_API_TOKEN` are required, read when the app starts, and the app refuses to start without them or with either client's development token, which a production server refuses. To run it against the development server, give the server and the built app the same new token. In the server's terminal, stop the server ([Server](#server), step 11) and start it again from `apps/server` with a generated `WEB_API_TOKEN`:

    ```bash
    export WEB_API_TOKEN="$(openssl rand -hex 32)"
    echo "$WEB_API_TOKEN"
    mix phx.server
    ```

    Then, in this terminal, export the same value, pasting the token the server's terminal printed between the quotes, and start the built app with it:

    ```bash
    export WEB_API_TOKEN='<the token the server terminal printed>'
    SERVER_BASE_URL=http://localhost:4000 SERVER_API_TOKEN="$WEB_API_TOKEN" node build
    ```

    Afterwards, restart the server without `WEB_API_TOKEN` (`unset WEB_API_TOKEN`, then `mix phx.server`) before going back to `vp dev` (step 5): `vp dev` sends the web app's development token, which a server holding another `WEB_API_TOKEN` refuses, so the page would show the server as down.

13. Install the Chromium build that Playwright 1.65.2 drives, once and again whenever the Playwright version changes. On Linux, add `--with-deps` to also install the system libraries Chromium needs (it runs `apt-get` through `sudo`):

    ```bash
    vp exec playwright install chromium
    ```

14. Run the Playwright smoke test. It builds the app, starts it with `node build` on http://127.0.0.1:4300 against a stub of the server's `/api/ping` on port 4301 that answers only the web app's test API token, so neither Phoenix nor Postgres needs to run, and checks in Chromium that the home page shows the server as up, runs without browser errors, and that nothing the browser receives holds the API token, and that the health check Coolify calls, `/health`, answers. A `test.only` left in a spec fails it. Both ports must be free; to run it in two checkouts at once, give one of them other ports with `E2E_WEB_PORT` and `E2E_SERVER_STUB_PORT`, for example `E2E_WEB_PORT=4310 E2E_SERVER_STUB_PORT=4311 vp run e2e` (the pre-push hook passes them on too). On a `git push`, the pre-push hook runs the same command when the pushed commits change `apps/web` or the branch is pushed for the first time, and skips it otherwise:

    ```bash
    vp run e2e
    ```

To build and run the production image, and for the settings Coolify deploys it with, see [Deployment](apps/web/README.md#deployment) in the web app's README.

### API clients

Both clients in `packages/` are generated from `api/openapi.json` and committed: the Elixir client in `packages/client_ex` by oapi_generator, the TypeScript types in `packages/client_ts` by openapi-typescript. Never edit the generated code by hand. The Elixir client also holds a hand-written HTTP transport, outside the generated folder ([packages/README.md](packages/README.md#client_ex) explains it). Generating them needs the Elixir toolchain and Vite+ with the workspace dependencies installed (steps 1 and 3 of the web app above); Postgres is not needed.

1. From the repository root, fetch the Elixir client's dependencies, its generator included (once, and again when `packages/client_ex/mix.lock` changes):

   ```bash
   cd packages/client_ex
   ```

   ```bash
   mix deps.get
   ```

2. Check that the Elixir client is formatted, that its `mix.lock` holds no entry that no dependency uses any more, that its hand-written code passes Credo in strict mode (`.credo.exs` leaves `lib/generated` out), that it compiles without warnings, that Dialyzer finds nothing (it builds PLTs into `_plts/` on its first run, like the bot's), and run its tests, which start a local HTTP server with Bypass and need no network. Its generator formats what it writes, so only a hand edit fails the first check. The second reads the generator from `deps/`, so it needs step 1:

   ```bash
   mix format --check-formatted
   ```

   ```bash
   mix deps.unlock --check-unused
   ```

   ```bash
   mix credo --strict
   ```

   ```bash
   mix compile --warnings-as-errors
   ```

   ```bash
   mix dialyzer
   ```

   ```bash
   mix test
   ```

3. From the repository root, check the TypeScript client's formatting, lint rules and types:

   ```bash
   cd packages/client_ts
   ```

   ```bash
   vp check
   ```

4. After changing an API route, controller operation or schema, regenerate the spec and both clients in one step, and commit the result. From the repository root, enter the server app and run `mix api.gen` there. It recompiles the server, writes `api/openapi.json`, then runs `mix generate` in `packages/client_ex` and `vp run generate` in `packages/client_ts`. Running it on an unchanged server leaves the working tree clean:

   ```bash
   cd apps/server
   ```

   ```bash
   mix api.gen
   ```

5. Before pushing, check for contract drift the way CI does, from `apps/server`. It runs `mix api.gen`, so it rewrites the spec and both clients in place, then fails if the spec (`api/openapi.json`) or a generated client (`packages/client_ex/lib/generated`, `packages/client_ts/src/openapi.ts`) differs from the last commit, printing the diff and any new file that is not committed (a staged change counts as a difference too). Changes elsewhere in the working tree, hand-written files in `api/` and `packages/` included, are ignored. When it fails, commit the regenerated files:

   ```bash
   mix api.check
   ```

### Bot

The bot lives in `apps/bot`; [its README](apps/bot/README.md) explains how to create a Discord bot and a test guild.

1. Enter the bot's folder:

   ```bash
   cd apps/bot
   ```

2. Install Hex and rebar, which Mix needs to fetch and build the dependencies (once per Elixir install):

   ```bash
   mise exec -- mix local.hex --force
   ```

   ```bash
   mise exec -- mix local.rebar --force
   ```

3. Fetch the dependencies:

   ```bash
   mise exec -- mix deps.get
   ```

4. Run the tests, unit and property-based. They need no Discord token and no network:

   ```bash
   mise exec -- mix test
   ```

5. Check the formatting. It fails if any file differs from what `mix format` writes, and `mix format` fixes them:

   ```bash
   mise exec -- mix format --check-formatted
   ```

6. Check that `mix.lock` holds no entry that no dependency uses any more, such as one left behind by removing a dependency from `mix.exs`. It counts the dependencies of every environment and reads them from `deps/`, so fetch them first (step 3). `mise exec -- mix deps.unlock --unused` removes such entries:

   ```bash
   mise exec -- mix deps.unlock --check-unused
   ```

7. Lint with Credo in strict mode. The checks are set in `apps/bot/.credo.exs`, and `mix credo explain` followed by the location Credo printed for an issue (`file:line:column`) tells why it matters:

   ```bash
   mise exec -- mix credo --strict
   ```

8. Check that the code compiles without warnings, in the test environment and in the production one the release is built in. Only the second fails when code calls a dependency that exists in dev and test only. `mix test --warnings-as-errors`, as CI runs it, also fails on a warning in a test file or a config file:

   ```bash
   MIX_ENV=test mise exec -- mix compile --warnings-as-errors
   ```

   ```bash
   MIX_ENV=prod mise exec -- mix compile --warnings-as-errors
   ```

9. Check types with Dialyzer. It runs in the test environment, like the tests. The first run builds the PLTs (the type information of Erlang, Elixir and the dependencies) into `_plts/`, which takes a few minutes; later runs reuse them and take seconds. A dependency change only updates the PLTs, and a new Erlang or Elixir version builds new ones. It fails on any warning:

   ```bash
   mise exec -- mix dialyzer
   ```

10. To connect to Discord, create a Discord application, its bot and a test server as [the bot's README](apps/bot/README.md#create-a-bot-and-a-test-guild) explains, then store the bot token and the test guild's ID in `apps/bot/.env` with `mix discord.setup`. It asks for the token without showing it, checks it with Discord, helps you add the bot to your test server and writes the file, which git ignores:

   ```bash
   mise exec -- mix discord.setup
   ```

11. Load `apps/bot/.env` into your shell:

   ```bash
   set -a; . ./.env; set +a
   ```

12. Start the bot:

   ```bash
   mise exec -- mix run --no-halt
   ```

   It logs `Discord bot ready as ...` with its guilds and whether the test guild is among them, then `Registered the /ping command in test guild ...` and `Connected to test guild ...`. In development it pings the server at `http://localhost:4000`, so start the server first ([Server](#server), step 11) and run `/ping` in your test guild: only you see the answer, `Up: the server answered "pong" to a ping.`, or `Down: the ping to the server failed.` when the server is not running. Set `SERVER_BASE_URL` to ping a server elsewhere. The bot sends the server its API token, `SERVER_API_TOKEN`, which in development defaults to `dev-only-bot-api-token-not-for-production`, the token the development server accepts for the bot. Outside development both are required (see the bot's [Configuration](apps/bot/README.md#configuration)).

To build and run the production image, and for the settings Coolify deploys it with and the production Discord application, see [Deployment](apps/bot/README.md#deployment) in the bot's README.

### Git hooks

[lefthook](https://lefthook.dev) 2.2.4 runs the git hooks defined in `lefthook.yml`. It is pinned in the root `package.json`, so `vp install` ([Web app](#web-app-appsweb), step 3) installs it, and it is the only hook manager: Vite+'s own staged-file hooks (`vp config`, `vp staged`) are not installed. The hooks run every check of the sections above, through `mise exec` and `vp`, so set those up first.

1. From the repository root, activate the hooks, once per clone (worktrees of the clone share them):

   ```bash
   vp exec lefthook install
   ```

   They then run on their own:

   - **commit-msg** strips Claude attribution from the message.
   - **pre-commit** blocks a commit whose added lines contain an em or en dash, or a process reference (story, ticket or acceptance-criteria ID). It also formats the staged files, and only those: `mix format` in `apps/server`, `apps/bot` and `packages/client_ex`, and Oxfmt through `vp fmt` in `apps/web` (`.svelte` files included), `packages/client_ts` and `tools/deploy`, then stages what it fixed. In a file that is only partly staged, lefthook sets the unstaged lines aside first and puts them back afterwards, still unstaged and unformatted. When the formatter changes a line that an unstaged edit also changes, it cannot put them back: it undoes the formatting, leaves both the staged and the unstaged changes as they were, and stops the commit. Stage the whole file and commit again. When the `mix.exs` or `mix.lock` of `apps/server`, `apps/bot` or `packages/client_ex` is staged, it also runs `mix deps.unlock --check-unused` there, which fails when `mix.lock` holds an entry that no dependency uses any more; `mix deps.unlock --unused` removes it. That check compiles nothing, so it stays fast, but it reads the dependencies from `deps/`, so fetch them first.
   - **pre-push** runs the full gate, the same commands CI runs, on the working tree, so uncommitted changes count too: the `server`, `bot` and `web` checks of the sections above and the `deploy` checks of [`tools/deploy`](tools/deploy/README.md) (`vp check`, `vp test` and actionlint on the workflows, in its pinned Docker image) in parallel, each group's checks one after the other, then contract drift (`mix api.check`). Every check runs whatever the pushed commits change, a push that only deletes files included, except the Playwright smoke test, which runs only when they change `apps/web` or the branch is pushed for the first time (`.lefthook/pre-push/web-e2e.sh`). The first run compiles each Elixir app for production and builds the Dialyzer PLTs, which takes a few minutes; later runs take under a minute. Before the server tests it makes sure Postgres is ready on `127.0.0.1:5432`: when the `db` container of `compose.yaml` runs, or nothing listens there, it runs `docker compose up -d --wait --no-recreate db`, which starts the container if needed and waits for its healthcheck; another Postgres already listening there is used as it is. The push is blocked when a check fails; the summary at the end marks it.

2. Run the pre-push gate without pushing. Run by hand, it runs every check, the smoke test included:

   ```bash
   vp exec lefthook run pre-push --force
   ```

   Or only one group's checks (`server`, `bot`, `web`, `deploy` or `contract-drift`), or one check by the name the summary shows, such as `web-fallow`:

   ```bash
   vp exec lefthook run pre-push --force --job server
   ```

`git commit --no-verify` and `git push --no-verify` skip the hooks, but CI runs the same gate on every pull request and every push to main.

Claude Code has hooks of its own in `.claude/settings.json`: a guard that runs the process-reference check before Claude commits, and, in cloud sessions only, a session start hook that brings up Docker and Postgres ([Claude Code cloud sessions](#claude-code-cloud-sessions)).

### Claude Code cloud sessions

A Claude Code cloud session (Claude Code on the web) needs Docker and the `db` service of `compose.yaml` for the server tests and the pre-push gate. The environment's setup script cannot start them, because it runs only when the container is built and the Docker daemon does not survive a worker restart. A SessionStart hook, `.claude/hooks/session-start.sh`, does it instead. It runs only when `CLAUDE_CODE_REMOTE` is `true`, so on your own machine it does nothing and Docker stays your business.

The hook also puts the toolchain on PATH for the session. The environment's setup script puts `mix`, `vp` and the Node.js that `vp` pins on PATH through `/etc/profile.d`, which only login shells read, and Claude Code's Bash tool does not start one. So at every session start the hook appends `export PATH="$HOME/.local/share/vite-plus/bin:$HOME/.local/share/mise/shims:$HOME/.local/bin:$PATH"` and `export LANG=C.UTF-8` to the file Claude Code names in `CLAUDE_ENV_FILE`, which applies them to every later Bash command of the session. Each line is added once, and it is written before the Docker work, so the toolchain is on PATH even when Docker fails. No export by hand is needed.

It runs at every session start, including a resume, `/clear` and a compaction, so a container whose daemon died is brought back the next time the session is resumed. When Docker answers and the `db` container is healthy, it only says so. Otherwise, as root, it starts `dockerd` detached (unless one is already starting, in which case it waits for that one), waits for it, then runs the pre-push step that brings Postgres up, `.lefthook/ensure-postgres.sh`. A lock keeps two hooks starting at once from starting two daemons. A `/var/run/docker.pid` left by the previous container, whose PID now belongs to another process, is removed first, since `dockerd` would otherwise refuse to start. The hook is synchronous, so the first test run does not race it: it can hold session start for up to about three minutes, since every wait and every Docker call is bounded by what is left of a 180 second budget, below the 200 second timeout it is registered with. It never stops the session from starting: when something fails it adds a one-line warning to the session, naming what failed and the commands to run by hand. A failure is also recorded in `/tmp/janus-session-start.failed`. For ten minutes after it, a run that does not find everything ready repeats the warning at once instead of trying again, so a `db` that keeps failing does not hold every resume, `/clear` and compaction for three minutes; a run that finds everything ready deletes the marker. Details go to `/tmp/janus-session-start.log`, and the daemon's own output to `/tmp/dockerd.log`.

It does not run between the turns of a live session. If `dockerd` dies in the middle of one, run the hook by hand from the repository root. Deleting the failure marker first makes it really try again, even within ten minutes of a failed run:

```bash
rm -f /tmp/janus-session-start.failed && CLAUDE_CODE_REMOTE=true .claude/hooks/session-start.sh
```

Or start both yourself, from the repository root, with the commands the hook runs:

```bash
dockerd >> /tmp/dockerd.log 2>&1 &
docker compose up -d --wait --no-recreate db
```

## Property-based tests

Invariants are tested with generated inputs: [StreamData](https://hexdocs.pm/stream_data) in the server and the bot, [fast-check](https://fast-check.dev) in the web app. Properties sit next to the unit tests and run with them in `mix test` and `vp test`, 100 generated cases each, so they need no command of their own.

When a property fails, the output shows the smallest input that still fails (the shrunk counterexample). To replay the same inputs, rerun `mix test` with the `--seed` it printed, or pass the `seed` and `path` fast-check printed to `fc.assert` as `{ seed, path }`.

## Continuous integration

[`.github/workflows/ci.yml`](.github/workflows/ci.yml) runs on every pull request and every push to main, with one job per app, `server`, `bot` and `web`, and one for the release tool, `deploy`. On a pull request, a `changes` job first lists the apps the change can affect and the other app jobs are skipped, which a required check counts as passed: a change to `packages/client_ex` or `packages/client_ts` also runs `server`, whose contract drift step regenerates both clients, a change to `docs/`, `tools/`, `.claude/` or a Markdown file runs no app job, and any path outside the apps runs all three. On main every job always runs. On a push to main, a `release` job then deploys to production once all four passed. The checks are not listed in the workflow: each job installs the toolchain it needs, pinned in `mise.toml` and the root `package.json` (lefthook included), then runs its group of the pre-push gate in `lefthook.yml` with `vp exec lefthook run pre-push --force --job <group>`, the same commands a push runs locally ([Git hooks](#git-hooks)). Run this way, outside a `git push`, every check of the app runs whatever the commit changed, so the Playwright smoke test runs on every change in CI. A failing check is named in the gate step's log, where its output is printed under its name, and in the summary at the end of that step.

- `server`: `mix format --check-formatted`, `mix deps.unlock --check-unused`, `mix credo --strict`, `mix compile --warnings-as-errors` in the test and production environments, `mix dialyzer` and `mix test --warnings-as-errors` (unit, property and integration tests), against a Postgres service container that uses the image pinned in `compose.yaml`. A step before the gate fails if the two image references differ, so move them in the same commit. A last step runs the `contract-drift` job, `mix api.check`, which fails on contract drift: a server change committed without regenerating the spec and both clients.
- `bot`: `mix format --check-formatted`, `mix deps.unlock --check-unused`, `mix credo --strict`, `mix compile --warnings-as-errors` in the test and production environments, `mix dialyzer` and `mix test --warnings-as-errors` (unit and property tests), then `mix format --check-formatted`, `mix deps.unlock --check-unused`, `mix credo --strict`, `mix compile --warnings-as-errors`, `mix dialyzer` and `mix test --warnings-as-errors` in `packages/client_ex`, the Elixir client the bot calls the server through. The job restores that client's dependencies and build from the cache and fetches its dependencies first, its generator included, since the lockfile check reads them from `deps/`. A last step builds the production image from `apps/bot/Dockerfile` with Buildx, from the repository root as Coolify does, and pushes it nowhere; its layers are cached in the GitHub Actions cache, so the dependency layers are rebuilt only when they change: the image's context lets in only the paths `apps/bot/Dockerfile.dockerignore` lists, so a new build input missing from that list fails here instead of in Coolify's build. The step after it starts the image without a Discord token and checks that the release exits non-zero naming the missing `DISCORD_BOT_TOKEN`, which shows the release boots and reads its configuration at runtime without connecting to Discord; the token is checked first, so the run says nothing about the other variables. The container is removed however the step ends, a run cut off after 2 minutes included, and its output is printed when the check fails.
- `web`: `vp check`, `vp run web#svelte-check`, `vp run web#fallow`, `vp run web#depcruise`, `vp build` and `vp test` (unit and property tests), `vp check` in `packages/client_ts`, the generated TypeScript client the web app will use, then the smoke test with `vp run web#e2e`, after the workflow installed Playwright's headless Chromium. A last step builds the production image from `apps/web/Dockerfile` with Buildx, from the repository root as Coolify does, and pushes it nowhere; its layers are cached in the GitHub Actions cache, so the dependency layers are rebuilt only when they change: the image's context lets in only the paths `apps/web/Dockerfile.dockerignore` lists, so a new build input missing from that list fails here instead of in Coolify's build. The step after it starts the image with `SERVER_BASE_URL` pointing at a port where nothing listens, and a throwaway `SERVER_API_TOKEN`, without which the app refuses to start, and checks two answers, retrying for up to a minute while the app starts: `/health` must answer `200` with the body `ok`, and the home page must answer `200` and contain `Down: the ping to the server failed`, which shows the app renders and that its production dependency, `openapi-fetch`, loads from the image's `node_modules`. The container is removed afterwards, and its log is printed when a check fails.

- `deploy`: `vp check` and `vp test` in [`tools/deploy`](tools/deploy/README.md), the release tool, then actionlint on the workflows, which also runs shellcheck on every `run:` block, in the official `rhysd/actionlint` image pinned by tag and digest (`.lefthook/pre-push/workflows-lint.sh`). Except on main, a last step prints the release's dry run: which services merging the commit into main would deploy, and in which stages, diffing against where it leaves main (`plan --base`). It calls neither Coolify nor GitHub and is also added to the job summary.
- `release`: only on a push to main, once `server`, `bot`, `web` and `deploy` passed. It deploys through Coolify the services whose paths changed since their last recorded deploy, the server first, then the bot and the web app side by side, and records each deploy as a GitHub deployment in the `production` environment, whose secret `COOLIFY_DEPLOY_TOKEN` holds the Coolify token. It is a job of this workflow rather than a separate one, so it runs on the same commit as the checks it waits for and its dry run is tried on every pull request. One release runs at a time and none is cancelled midway. [`tools/deploy/README.md`](tools/deploy/README.md) explains the records, the order and what happens after a failed deploy.

Besides the gate, the workflow fails when a lock file is out of date, while it installs the dependencies (`mix deps.get --check-locked`, `vp install --frozen-lockfile`), and when the Postgres images differ.

In the `server` and `bot` jobs, `mix compile` also checks the dependency direction between layers and contexts with boundary, so a wrong-way call fails the build (see [Boundaries](apps/server/README.md#boundaries)).

The Elixir jobs cache each app's Dialyzer PLTs (`apps/<app>/_plts`, and `packages/client_ex/_plts` in the `bot` job) through [`.github/actions/dialyzer-plts`](.github/actions/dialyzer-plts/restore/action.yml), keyed on `mise.toml`, the app's `mix.lock` and its `mix.exs`. With an exact hit Dialyzer starts at once. After a change to `mix.lock` or `mix.exs`, the newest PLTs built with the same toolchain are restored and the gate's `mix dialyzer` only analyses the changed dependencies again; a change to `mise.toml` builds them from scratch. After the gate, even when it fails, `mix dialyzer --plt` brings the PLTs up to date, since the gate may have stopped before Dialyzer ran, and they are saved, so a run that finds a type error or fails an earlier check still keeps them. When the app does not compile, they are left unsaved rather than saved out of date.
