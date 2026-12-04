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
docs/            design and story slicing
compose.yaml     local Postgres for development and tests
lefthook.yml     git hooks
mise.toml        pinned Erlang and Elixir
```

The Elixir apps are separate Mix projects linked by path dependencies. The TypeScript side uses pnpm workspaces driven by Vite+. The server's OpenAPI spec in `api/` is the only contract between the server and its two clients, and both clients in `packages/` are generated from it.

Each folder has a README saying what it will hold. The apps are not scaffolded yet, so the only thing to run so far is the local database; each app adds its own setup steps below when it lands.

## Setup

### Prerequisites

- [Git](https://git-scm.com/)
- [mise](https://mise.jdx.dev/getting-started.html), which installs the pinned Erlang and Elixir from `mise.toml`. For example: `npm install -g @jdxcode/mise` or `brew install mise`
- [lefthook](https://lefthook.dev/installation/) 2.2.4, the git hook manager. For example: `npm install -g lefthook@2.2.4` or `brew install lefthook`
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

3. Activate the git hooks. They strip Claude attribution from commit messages and block commits that add em or en dashes or process references (story, ticket or acceptance-criteria IDs) to source files:

   ```bash
   lefthook install
   ```

4. Check the toolchain:

   ```bash
   mise exec -- elixir --version
   ```

   It should report Elixir 1.20.3 compiled with Erlang/OTP 29.

   If Elixir also warns that the VM is running with latin1 name encoding, your shell has no UTF-8 locale (common in minimal containers). Set one, for example `export LANG=C.UTF-8`, and run the check again.

5. Start Postgres 19. It runs the same pinned image as production and CI, keeps its data in the `janus_pgdata` volume, and restarts with Docker, so you start it once and leave it running:

   ```bash
   docker compose up -d db
   ```

   Check that it is up:

   ```bash
   docker compose exec db psql -U postgres -c 'SELECT version();'
   ```

   It should report PostgreSQL 19.0. If the container is still starting, wait a few seconds, or start it with `docker compose up -d --wait db`, which returns once the healthcheck passes.

   The database listens on `127.0.0.1:5432`, user `postgres`, password `postgres` (local only, never used outside your machine). The server's dev and test databases, `janus_dev` and `janus_test`, are created by `mix ecto.create`. If another Postgres already uses port 5432, stop it first. `docker compose down` stops the container and keeps the data; `docker compose down -v` also deletes the volume.

### Server

The Phoenix server lives in `apps/server`. Run these steps with Postgres up (step 5). The commands assume mise is activated in your shell; if it is not, prefix each `mix` command with `mise exec --`.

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

3. Fetch the dependencies and create and migrate the `janus_dev` database:

   ```bash
   mix setup
   ```

4. Run the tests. This creates and migrates `janus_test` first:

   ```bash
   mix test
   ```

5. Check the formatting. It fails if any file differs from what `mix format` writes, and `mix format` fixes them:

   ```bash
   mix format --check-formatted
   ```

6. Lint with Credo in strict mode. The checks are set in `apps/server/.credo.exs`, and `mix credo explain` followed by the location Credo printed for an issue (`file:line:column`) tells why it matters:

   ```bash
   mix credo --strict
   ```

7. Check that the code compiles without warnings, in the test environment and in the production one the release is built in. Only the second fails when code calls a dependency that exists in dev and test only. `mix test --warnings-as-errors`, as CI runs it, also fails on a warning in a test file, a config file or a migration:

   ```bash
   MIX_ENV=test mix compile --warnings-as-errors
   ```

   ```bash
   MIX_ENV=prod mix compile --warnings-as-errors
   ```

8. Regenerate the OpenAPI spec into `api/openapi.json`. Running it on an unchanged server leaves the file as it is. It does not touch the generated clients, so after changing an API route, controller operation or schema, run `mix api.gen` instead (see [API clients](#api-clients)):

   ```bash
   mix api.spec
   ```

9. Start the server on `http://localhost:4000`:

   ```bash
   mix phx.server
   ```

   From another terminal, check its health:

   ```bash
   curl -i http://localhost:4000/health
   ```

   It should answer `200 OK` with `{"status":"ok"}`. It answers `503 Service Unavailable` with `{"status":"unavailable"}` when the database does not respond.

   Then call the API:

   ```bash
   curl -i http://localhost:4000/api/ping
   ```

   It should answer `200 OK` with `{"message":"pong"}`.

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

6. Run the tests:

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

11. Build the production server into `build/`:

    ```bash
    vp build
    ```

### API clients

Both clients in `packages/` are generated from `api/openapi.json` and committed: the Elixir client in `packages/client_ex` by oapi_generator, the TypeScript types in `packages/client_ts` by openapi-typescript. Never edit them by hand. Generating them needs the Elixir toolchain and Vite+ with the workspace dependencies installed (steps 1 and 3 of the web app above); Postgres is not needed.

1. From the repository root, fetch the Elixir client's generator (once, and again when `packages/client_ex/mix.lock` changes):

   ```bash
   cd packages/client_ex
   ```

   ```bash
   mix deps.get
   ```

2. Check that the Elixir client is formatted and compiles without warnings. Its generator formats what it writes, so only a hand edit fails the first check:

   ```bash
   mix format --check-formatted
   ```

   ```bash
   mix compile --warnings-as-errors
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

4. Run the tests. They need no Discord token and no network:

   ```bash
   mise exec -- mix test
   ```

5. Check the formatting. It fails if any file differs from what `mix format` writes, and `mix format` fixes them:

   ```bash
   mise exec -- mix format --check-formatted
   ```

6. Lint with Credo in strict mode. The checks are set in `apps/bot/.credo.exs`, and `mix credo explain` followed by the location Credo printed for an issue (`file:line:column`) tells why it matters:

   ```bash
   mise exec -- mix credo --strict
   ```

7. Check that the code compiles without warnings, in the test environment and in the production one the release is built in. Only the second fails when code calls a dependency that exists in dev and test only. `mix test --warnings-as-errors`, as CI runs it, also fails on a warning in a test file or a config file:

   ```bash
   MIX_ENV=test mise exec -- mix compile --warnings-as-errors
   ```

   ```bash
   MIX_ENV=prod mise exec -- mix compile --warnings-as-errors
   ```

8. To connect to Discord, set the bot token and, optionally, the ID of your test guild:

   ```bash
   export DISCORD_BOT_TOKEN=your-bot-token
   ```

   ```bash
   export DISCORD_TEST_GUILD_ID=your-test-guild-id
   ```

9. Start the bot:

   ```bash
   mise exec -- mix run --no-halt
   ```

   It logs `Discord bot ready as ...` with its guilds and whether the test guild is among them, then `Connected to test guild ...`.

## Continuous integration

[`.github/workflows/ci.yml`](.github/workflows/ci.yml) runs on every push and pull request, with one job per app: `server`, `bot` and `web`. Each job installs the toolchain pinned in `mise.toml` or the root `package.json`, then builds and tests its app:

- `server`: `mix format --check-formatted`, `mix credo --strict`, `mix compile --warnings-as-errors` in the test and production environments, and `mix test --warnings-as-errors`, against a Postgres service container that uses the image pinned in `compose.yaml`. The job fails if the two image references differ, so move them in the same commit.
- `bot`: `mix format --check-formatted`, `mix credo --strict`, `mix compile --warnings-as-errors` in the test and production environments, and `mix test --warnings-as-errors`, then `mix format --check-formatted` and `mix compile --warnings-as-errors` in `packages/client_ex`, the generated Elixir client the bot will use.
- `web`: `vp install --frozen-lockfile`, then `vp check`, `vp run web#svelte-check`, `vp run web#fallow`, `vp run web#depcruise`, `vp build` and `vp test`, then `vp check` in `packages/client_ts`, the generated TypeScript client the web app will use. A format, lint or type error in `apps/web` fails it.

In the `server` and `bot` jobs, `mix compile` also checks the dependency direction between layers and contexts with boundary, so a wrong-way call fails the build (see [Boundaries](apps/server/README.md#boundaries)).
