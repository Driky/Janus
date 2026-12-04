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
lefthook.yml     git hooks
mise.toml        pinned Erlang and Elixir
```

The Elixir apps are separate Mix projects linked by path dependencies. The TypeScript side uses pnpm workspaces driven by Vite+. The server's OpenAPI spec in `api/` is the only contract between the server and its two clients, and both clients in `packages/` are generated from it.

Each folder has a README saying what it will hold. The apps are not scaffolded yet, so there is nothing to build or run so far; each app adds its own setup steps below when it lands.

## Setup

### Prerequisites

- [Git](https://git-scm.com/)
- [mise](https://mise.jdx.dev/getting-started.html), which installs the pinned Erlang and Elixir from `mise.toml`. For example: `npm install -g @jdxcode/mise` or `brew install mise`
- [lefthook](https://lefthook.dev/installation/) 2.2.4, the git hook manager. For example: `npm install -g lefthook@2.2.4` or `brew install lefthook`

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

5. To connect to Discord, set the bot token and, optionally, the ID of your test guild:

   ```bash
   export DISCORD_BOT_TOKEN=your-bot-token
   ```

   ```bash
   export DISCORD_TEST_GUILD_ID=your-test-guild-id
   ```

6. Start the bot:

   ```bash
   mise exec -- mix run --no-halt
   ```

   It logs `Discord bot ready as ...` with its guilds and whether the test guild is among them, then `Connected to test guild ...`.
