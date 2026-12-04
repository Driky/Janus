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
