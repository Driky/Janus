# apps/bot

The Discord bot: its own Mix project and release, built on [Nostrum](https://hex.pm/packages/nostrum) 0.10.4. It holds no state and reaches the server only over HTTP, through the Elixir client in `packages/client_ex`. See [Stack](../../docs/design.md#stack) and [Bot and server communication](../../docs/design.md#bot-and-server-communication).

So far it connects to Discord, logs that it is ready with the guilds (Discord servers) it is in, and answers one slash command, `/ping`, which checks that it reaches the server:

- On READY it registers `/ping` in the test guild when `DISCORD_TEST_GUILD_ID` is set, where the command shows up at once, and globally otherwise, as in production. It logs where, or why Discord refused. It then logs one line with the settings of its Discord application, so the Developer Portal settings can be checked from the log (see [The application settings line](#the-application-settings-line)).
- While it is connected to Discord's gateway, it keeps a file fresh for the container's health check (see [Health check](#health-check)).
- When a member runs `/ping`, it first answers with a deferred response that only that member sees, which Discord shows as the bot thinking, because the server may take up to the ping's 3 second timeout and Discord drops an interaction that gets no response within 3 seconds. It then pings the server's `/api/ping` through the client, with its API token, and edits the response into `Up: the server answered "pong" to a ping.`, with what the server answered, or `Down: the ping to the server failed.`, the same wording as the web app's home page.
- Every failure gives the same `Down` reply: the server refusing the connection, an error status, no answer within 3 seconds, a body that is not the `PingResponse` the API spec describes, or a request that crashes. The cause goes to the log only, one warning line per cause, such as `Ping to the server at http://localhost:4000 failed: it answered with status 503.` The server refusing the bot's API token gives the same `Down` reply, and its own line: `Ping to the server at http://localhost:4000 failed: the server rejected the bot's API token (401); check SERVER_API_TOKEN.` No log line holds the token.
- Once the response is deferred, Discord shows the bot thinking until the response is edited, so the edit always follows: should the ping itself crash, from a bug in the bot, the response is still edited into the `Down` reply, and the crash is logged as an error, `The ping for the /ping interaction ... crashed: ...`.

## Layers

The bot is the Discord Integration bounded context, `Bot.Discord`, split like every context of the server into three layers checked at compile time by [boundary](https://hex.pm/packages/boundary):

| Layer | Module | May use |
| --- | --- | --- |
| Domain | `Bot.Discord.Domain` | Nothing outside itself and Elixir's standard library |
| Application | `Bot.Discord.Application` | Domain |
| Infrastructure | `Bot.Discord.Infrastructure` | Domain, Application and libraries such as Nostrum |

Put a module under the layer it belongs to: the Nostrum consumer is `Bot.Discord.Infrastructure.Consumer`, the ping reply `Bot.Discord.Domain.ServerPing`, the `/ping` use case `Bot.Discord.Application.PingServer`, the server port it calls `Bot.Discord.Application.Server`, and the port's implementation over the client `Bot.Discord.Infrastructure.ServerClient`. A layer exports the modules the layers above it use (`exports` in its `use Boundary`). A call the table does not allow fails `mix compile`, and so `mix test`. `Bot.Application` is the composition root and may call `Bot.Discord` and what it exports. It also names the context's processes to supervise, such as the consumer, without the context exporting them: boundary checks calls, not module names used as values (its `aliases` check is off), so this compiles, and only the composition root may do it. Domain and Application are strict, so they reach no library outside Elixir's standard library (`Logger` counts as one); to allow one, list it in that layer's `deps` and in `Bot.Discord`'s.

Developer tools that the bot never runs live in `dev/`, which compiles in dev and test only, outside `Bot.Discord`: `mix discord.setup` is the boundary `Bot.DiscordSetup`, which uses no other part of the bot.

## Configuration

Settings come from environment variables, read in `config/runtime.exs`. Never commit them. `mix discord.setup` writes the two Discord ones to `apps/bot/.env`, which git ignores (see [Create a bot and a test guild](#create-a-bot-and-a-test-guild)).

| Variable | Required | Meaning |
| --- | --- | --- |
| `DISCORD_BOT_TOKEN` | Yes | The bot's token, from the Bot tab of the application in the Discord Developer Portal |
| `DISCORD_TEST_GUILD_ID` | No | The ID of the guild (Discord server) you test the bot in. When set, the bot logs whether it reached that guild and registers its commands there |
| `SERVER_BASE_URL` | In production | The server's base URL, an absolute http or https URL such as `http://server:4000`; the same variable as the web app's. In development it defaults to `http://localhost:4000`, where `mix phx.server` listens |
| `SERVER_API_TOKEN` | In production | The bot's API token, which it sends the server as `Authorization: Bearer <token>`: the server's `BOT_API_TOKEN`. At least 32 visible ASCII characters (no spaces, control characters or newlines); generate one with `openssl rand -hex 32`. In development it defaults to `dev-only-bot-api-token-not-for-production`, the development server's default for `BOT_API_TOKEN` |

Without `DISCORD_BOT_TOKEN`, or outside development without `SERVER_BASE_URL` or `SERVER_API_TOKEN`, the bot refuses to start and says which variable is missing. It also refuses a `SERVER_API_TOKEN` shorter than 32 characters or with a character outside visible ASCII, in development too, and outside development either client's development default (`dev-only-bot-api-token-not-for-production` or `dev-only-web-api-token-not-for-production`), which the server refuses in production, and never prints the value. It also refuses a `SERVER_BASE_URL` that is not an absolute http or https URL with a host, that has a port outside 1 to 65535, or that holds user information (`user:password@`), a query (`?...`) or a fragment (`#...`): user information would end up in every failed ping's log line, and the client appends the API's paths to the base URL.

Which modules the consumer reaches Discord's REST API and the server through is wired in `config/config.exs` (`:discord_api` and `:server`): Nostrum calls the consumer without arguments, in a new process for each event, so they cannot be passed to it. The tests wire Mox mocks there instead. Tests need none of these variables: Nostrum does not start in the test environment, so tests use no Discord token and no network, and `config/config.exs` sets a fixed `server_api_token` for them.

## Create a bot and a test guild

Do these steps once, in the browser and the Discord app. `mix discord.setup` then stores the token and the test guild for you.

Development needs a Discord application of its own, separate from the production one, with its own token. The bot overwrites the commands it registers on every start: a development run would otherwise replace production's commands, or leave its own behind for production's users.

1. In the [Discord Developer Portal](https://discord.com/developers/applications), select New Application, give it a name (for example `Janus dev`) and create it.
2. On the application's Installation page, set Install Link to None and save. Discord does not let a bot be private while its application has an install link.
3. On the Bot page, turn Public Bot off and save, so that only you can add the bot to a server.
4. On the same page, leave the three Privileged Gateway Intents (Presence, Server Members, Message Content) off. The bot uses only the guilds intent (see `config/config.exs`), which is not privileged.
5. Still on the Bot page, select Reset Token, confirm, and copy the token. Discord shows it only once: if you lose it, reset it again. Never paste it into a chat, an issue or a commit.
6. In the Discord app, create a server to test in: the + button at the bottom of the server list, then Create My Own. A server of your own keeps the bot's tests away from other people.

Then, from `apps/bot`:

```bash
mix discord.setup
```

Paste the token at the prompt. Nothing shows while you paste or type, not even stars. The task then:

1. checks the token with Discord and names the bot. If Discord rejects the token, it says so and writes nothing;
2. lists the servers the bot is in. A new bot is in none, so it prints a link that adds the bot to a server: open it, pick your test server, select Authorize, then press Enter in the terminal. It then proposes that server as the test guild. If the bot is in several servers, it numbers them and you pick one. You can skip the test guild, which is optional;
3. writes `DISCORD_BOT_TOKEN` and `DISCORD_TEST_GUILD_ID` to `apps/bot/.env`, which git ignores and only you can read (mode 0600), and prints the commands to run the bot. It refuses to write the file if git does not ignore it, and keeps any other line already in it.

The task can also read the token from a password manager's command line: pipe the command that prints the token into `mix discord.setup`, and it reads the token from standard input instead of asking.

Run it again whenever you like, for example after resetting the token: it offers to keep the token already in `.env`, which it checks with Discord again, or to replace it, and it proposes the test guild already there.

`mix discord.setup` is a developer tool. It lives in `dev/`, which compiles in dev and test only, so the release holds none of it and `MIX_ENV=prod mix discord.setup` finds no such task. It sends its requests through the proxy that `HTTPS_PROXY` names, if any.

## Run

From `apps/bot`, load `.env` into your shell. This exports its variables to the shell, and to the programs you start from it, until you close it:

```bash
set -a; . ./.env; set +a
```

Then start the bot:

```bash
mix run --no-halt
```

Once connected, the bot logs lines like these:

```
[info] Discord bot ready as Janus#4821. Guilds: 1100000000000000001. Test guild 1100000000000000001 is among them.
[info] Connected to test guild Janus test (1100000000000000001).
```

If the test guild is not among the bot's guilds, the first line is a warning that asks you to invite the bot to it. A wrong token stops Nostrum at start-up with `Authentication rejected, invalid token`. The bot then registers `/ping` and logs `Registered the /ping command in test guild 1100000000000000001.`, followed by its application's settings, for a development application owned by your own account:

```
[info] Discord application 1200000000000000001 (Janus dev): public bot off, requires code grant off, privileged intents none (flags 0), owned by a user, not a team, install link none.
```

### Try /ping

1. Start the server on `http://localhost:4000` (see [Server](../../README.md#server), step 11 of the root README).
2. In the terminal where you loaded `.env`, start the bot as above. In development it pings `http://localhost:4000`; to ping a server elsewhere, set `SERVER_BASE_URL` first, for example `export SERVER_BASE_URL=http://localhost:4123`, and, unless that server runs in development with its default tokens, set `SERVER_API_TOKEN` to that server's `BOT_API_TOKEN` too.
3. In your test guild, type `/ping` and pick the bot's command. Only you see the answer: `Up: the server answered "pong" to a ping.`
4. Stop the server and run `/ping` again: the answer is `Down: the ping to the server failed.`, and the bot's log says why, for example `Ping to the server at http://localhost:4000 failed: the server is unreachable (connection refused).`

Without `DISCORD_TEST_GUILD_ID` the command is registered globally instead, which Discord can take a while to show in every guild.

The bot registers its commands in one place per run and never removes those it registered in the other. After a run without `DISCORD_TEST_GUILD_ID`, the global `/ping` stays registered, so once you set a test guild again, `/ping` shows up twice there: the guild command and the global one, which both reach the same bot. The bot has no way to clear it, so remove it by hand, with the token from `.env`: send `PUT https://discord.com/api/v10/applications/<application id>/commands`, where the application ID is on the General Information page of the application in the Developer Portal, with the body `[]` and the header `Authorization: Bot <token>`, for example with curl. Discord can take a while to drop it from the guild.

## Test

```bash
mix test
```

The tests feed the consumer the event structs Nostrum would deliver, and replace Discord's REST API, behind `Bot.Discord.Infrastructure.DiscordApi`, with a [Mox](https://hex.pm/packages/mox) mock, so Discord is mocked at the Nostrum boundary. The health file process reads the gateway sessions through `Bot.Discord.Infrastructure.GatewaySessions`, which the tests mock too, and writes the file in each test's temporary directory; only `NostrumGatewaySessions`, the thin part that walks Nostrum's processes, runs against the real gateway alone. The server client's tests, and the tests that run `/ping` through the consumer, the use case and the real client (one of them checks that the bot sends its API token), ping a local HTTP server started by [Bypass](https://hex.pm/packages/bypass) that answers like the server's `/api/ping`. Property tests written with StreamData run with them.

## Deployment

Coolify builds the bot's image from [`Dockerfile`](Dockerfile), with the repository root as the build context: the bot depends on the generated client in `packages/client_ex` by path (`../../packages/client_ex`), so the image keeps the repository's layout under `/app` and builds from `/app/apps/bot`. [`Dockerfile.dockerignore`](Dockerfile.dockerignore) keeps the context to the bot's `mix.exs`, `mix.lock`, `config/` and `lib/`, and the client's `mix.exs` and `lib/`: about 70 kB of sources, where the whole checkout with its fetched dependencies and builds is over 450 MB. The client's `mix.lock` stays out, since the bot's `mix.lock` pins the client's dependencies too, and so do its tests, its `generator/` and the bot's `.env`. BuildKit reads that file because it sits next to the Dockerfile under the Dockerfile's name, so it applies to this image only.

The build needs BuildKit, Docker's default builder and the one Coolify uses, for the context file and the `RUN --mount` build secret. The CI `bot` job builds the image the same way on every push, so a build input missing from the allowlist fails there before it fails in Coolify, then checks that the release refuses to start without a Discord token (see [Continuous integration](../../README.md#continuous-integration)).

- **Builder:** the server's: `erlang:29.0.6-slim`, pinned by tag and digest, with Elixir 1.20.3 installed from its official release for OTP 29 and checked against the release's published SHA-256, and Hex 2.7.0 and rebar3 3.28.0 as in CI. It fetches the production dependencies, the client's included, with `mix deps.get --only prod --check-locked`, which fails when `mix.lock` is out of date, compiles them without the client (`mix deps.compile --skip-local-deps`), then the client and the bot with `mix compile`, and builds the default release, `bot`. `mix.exs` needs no `releases` entry for it.
- **Runner:** the server's `debian:trixie-*-slim`, pinned by tag and digest: Debian 13, the release the Erlang image is built on, so the ERTS shipped in the release finds the same libraries. It adds those libraries and CA certificates, which the server client verifies an `https` `SERVER_BASE_URL` against; Nostrum verifies Discord with the CA list of the `certifi` package inside the release. It adds no `curl`: the health check runs `find`, which every Debian image has. It runs the release as the unprivileged `bot` user from `/app`. The release belongs to root, so the `bot` user can read it but not change it: a compromised bot process cannot persist by rewriting its own code or config, which stays as built until the next deploy. The release's runtime writes go to `/tmp` instead (`RELEASE_TMP`, `ERL_CRASH_DUMP` and the health file). It turns Erlang distribution off (`RELEASE_DISTRIBUTION=none`, as for the [server](../server/README.md#distribution)), so nothing listens: no epmd, no distribution port. It declares no port, since the bot only connects out, to Discord and to the server. Its start command is exec form, `bin/bot start`, so the BEAM runs as PID 1 and gets `docker stop`'s SIGTERM; the bot stops in well under a second.
- **Behind a TLS-intercepting proxy:** the download steps take an optional build secret, `ca_bundle`, mounted over the system CA bundle for that step only. Coolify passes none. Pass a full CA bundle with `--secret id=ca_bundle,src=<path>` when your network re-signs TLS.

The release reads its configuration when it starts (`config/runtime.exs`), so none of it is baked into the image. In production:

| Variable | Value |
| --- | --- |
| `SERVER_BASE_URL` | `http://janus-server:4000`: the server's network alias on the Docker network the resources share, as for the web app. The server answers it over plain HTTP, since the request carries no `X-Forwarded-Proto` (see the server's [Deployment](../server/README.md#deployment)) |
| `DISCORD_BOT_TOKEN` | The production application's token (see [The production Discord application](#the-production-discord-application)). Runtime only: Coolify must not make it available at build time, where it would be handed to `docker build` |
| `SERVER_API_TOKEN` | The bot's API token, the same value as the server's `BOT_API_TOKEN` (see [Configuration](#configuration)). Runtime only, like the Discord token |
| `DISCORD_TEST_GUILD_ID` | Not set. Without it the bot registers `/ping` globally, in every guild it is in; with it, production would register the command in that one guild only |

Without `DISCORD_BOT_TOKEN`, `SERVER_BASE_URL` or a valid `SERVER_API_TOKEN`, the release exits at once with a message naming the variable (see [Configuration](#configuration)).

### Health check

The bot listens on no port, so Coolify cannot ask it over HTTP whether it is up, and a port opened only for that would be one more thing listening. Instead the check is a command run inside the container, on a file the bot keeps fresh:

- `Bot.Discord.Infrastructure.HealthFile`, started with the consumer, checks every 10 seconds whether the bot is connected to Discord's gateway: whether a Nostrum shard session is in its connected state and had its last heartbeat acknowledged no more than two heartbeat intervals ago (`Bot.Discord.Infrastructure.GatewayHealth`). Discord asks for a heartbeat about every 41 seconds, and Nostrum reconnects when one goes unacknowledged, so a working session is never further behind. When the bot is connected, it touches `/tmp/janus-bot-healthy`; when it is not, it removes the file. It also removes a file left by an earlier run when it starts. The path and the interval are set in `config/config.exs` (`:health_file`).
- The check succeeds only when the file exists and was modified less than a minute ago:

  ```sh
  test -n "$(find /tmp/janus-bot-healthy -mmin -1)"
  ```

  It fails within 10 seconds of the bot losing the gateway, and within a minute when the bot stops refreshing the file at all, for example a hung VM.
- Timings, in the image's `HEALTHCHECK`: every 15 seconds, a 5 second timeout, 3 retries, and a 60 second start period with checks every 2 seconds. The start period covers the VM starting and Nostrum connecting and identifying, a few seconds, with room for Discord's connection queue; the bot's first check comes 10 seconds after it starts, so a healthy bot turns healthy after about 12 seconds. Three failures in a row, at least 45 seconds, then mark it unhealthy, which outlasts a gateway resume of a few seconds.
- A failure to write or remove the file is logged as a warning, and the bot keeps answering Discord: only the health check fails. So is a failure to read the shard sessions, which counts as not connected.

`docker inspect -f '{{.State.Health.Status}}' <container>` shows the result of the image's own `HEALTHCHECK`; Coolify runs the same command as its health check (see [Coolify settings](#coolify-settings)).

### The application settings line

On READY, after registering `/ping`, the bot asks Discord for its own application (`GET /applications/@me`) and logs one line with only the facts that show the Developer Portal settings: never the answer itself, which holds more, and never the token. For the production application it must read:

```
[info] Discord application <application id> (Janus): public bot off, requires code grant off, privileged intents none (flags <n>), owned by team <team id> (<team name>), install link none.
```

- `public bot`: the Bot page's Public Bot switch (`bot_public`).
- `requires code grant`: the Bot page's Requires OAuth2 Code Grant switch (`bot_require_code_grant`).
- `privileged intents`: the Bot page's Privileged Gateway Intents switches, read from the application's `flags`: `GATEWAY_PRESENCE`, `GATEWAY_GUILD_MEMBERS` and `GATEWAY_MESSAGE_CONTENT`, or their `_LIMITED` forms for a bot that is not verified, by Discord's names, or `none`. The raw flags follow in parentheses; other flags, such as `APPLICATION_COMMAND_BADGE` (8388608) once the application has commands, can make them non-zero while no intent is on.
- `owned by`: `team <id> (<name>)` for an application owned by a Developer Team, or `a user, not a team`.
- `install link`: the Installation page's Install Link setting: `none`, `Discord provided` (`install_params` set) or `custom URL` (`custom_install_url` set).

When Discord refuses the request, the line is a warning with the reason, `Could not fetch the Discord application's settings: ...`; when the answer lacks one of these facts, a warning that says so. Neither stops the bot, and `/ping` is registered first either way.

### Run the image locally

From the repository root:

1. Build the image. Its build context is the repository root:

   ```bash
   docker build -f apps/bot/Dockerfile -t janus-bot .
   ```

2. Start it with your development application's token and test guild from `apps/bot/.env` (see [Run](#run)), on the compose network where the server's image runs as `janus-server` (see the server's [Run the image locally](../server/README.md#run-the-image-locally)), with the server's `BOT_API_TOKEN` from that shell as the bot's `SERVER_API_TOKEN`. `-e NAME` without a value passes the variable from your shell, so no token appears on the command line:

   ```bash
   set -a; . apps/bot/.env; set +a
   export SERVER_API_TOKEN="$BOT_API_TOKEN"
   docker run -d --name janus-bot --network janus_default -e DISCORD_BOT_TOKEN -e DISCORD_TEST_GUILD_ID -e SERVER_API_TOKEN -e SERVER_BASE_URL=http://janus-server:4000 janus-bot
   ```

3. Check the log for the ready, registration and application settings lines, and the health check, which turns `healthy` about 12 seconds after the start:

   ```bash
   docker logs janus-bot
   docker inspect -f '{{.State.Health.Status}}' janus-bot
   ```

   Run `/ping` in your test guild: it answers `Up` while the server's image runs.

4. Clean up:

   ```bash
   docker rm -f janus-bot
   ```

### Coolify settings

| Setting | Value |
| --- | --- |
| Build pack | Dockerfile |
| Base directory | `/` |
| Dockerfile location | `/apps/bot/Dockerfile` |
| Domains | None: the bot serves nothing |
| Ports exposes | None |
| Port mappings | None |
| Destination | The server's: `janus-server` resolves only on its Docker network |
| Health check | Command `test -n "$(find /tmp/janus-bot-healthy -mmin -1)"`, every 15 seconds, timeout 5 seconds, 3 retries, start period 60 seconds: the image's `HEALTHCHECK` (see [Health check](#health-check)) |
| Environment variables | `SERVER_BASE_URL=http://janus-server:4000`, `DISCORD_BOT_TOKEN` (runtime only), the server API token (`SERVER_API_TOKEN`); never `DISCORD_TEST_GUILD_ID` |
| Auto deploy | Off: Coolify's own auto deploy builds every push, before CI has passed (see [Deployment](../../docs/design.md#deployment)) |
| Deploy | Always with force (without cache): this repository uses SHA-256 object IDs, so Coolify tags every image `:HEAD` instead of the commit, and a deploy without force can reuse the image of an earlier commit |

**Rolling updates:** Coolify starts the new container and stops the old one once the new one is healthy, so for a few seconds during a deploy two bots run with the same token. Discord delivers each interaction to both, both try to acknowledge it, and the second acknowledgement fails and is logged as `Could not acknowledge the /ping interaction ...`; the member still gets one answer. That is acceptable for now.

### The production Discord application

Production has a Discord application of its own, separate from every developer's: the bot overwrites the commands it registers on every start, and each application has its own token. A Developer Team owns it, so it does not depend on one person's account.

1. In the [Discord Developer Portal](https://discord.com/developers/applications), open Teams, create a team and invite the people who manage the bot.
2. Create the application with New Application, choosing the team as its owner, and name it `Janus`.
3. On the Installation page, set Install Link to None and save. Discord does not let a bot be private while its application has an install link.
4. On the Bot page, turn Public Bot off, leave Requires OAuth2 Code Grant off, leave the three Privileged Gateway Intents (Presence, Server Members, Message Content) off, and save. The bot uses only the guilds intent, which is not privileged.
5. Still on the Bot page, select Reset Token and paste the token straight into the `DISCORD_BOT_TOKEN` variable of the bot's Coolify resource, as a runtime-only variable. Do not keep it anywhere else; to replace it, reset it again.
6. Add the bot to the server with this link, where `<application id>` is on the application's General Information page. It asks only for the `bot` and `applications.commands` scopes and no permission:

   ```
   https://discord.com/oauth2/authorize?client_id=<application id>&scope=bot+applications.commands&permissions=0
   ```

7. Deploy, then check the log: `Discord bot ready as Janus#...` with the server among its guilds, `Registered the /ping command globally.`, and [the application settings line](#the-application-settings-line) as above. A global command can take a while to show up in every guild. Then run `/ping` in the server: it answers `Up: the server answered "pong" to a ping.`
