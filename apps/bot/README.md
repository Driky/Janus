# apps/bot

The Discord bot: its own Mix project and release, built on [Nostrum](https://hex.pm/packages/nostrum) 0.10.4. It holds no state and reaches the server only over HTTP, through the Elixir client in `packages/client_ex`. See [Stack](../../docs/design.md#stack) and [Bot and server communication](../../docs/design.md#bot-and-server-communication).

So far it connects to Discord, logs that it is ready with the guilds (Discord servers) it is in, and answers one slash command, `/ping`, which checks that it reaches the server:

- On READY it registers `/ping` in the test guild when `DISCORD_TEST_GUILD_ID` is set, where the command shows up at once, and globally otherwise, as in production. It logs where, or why Discord refused.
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

If the test guild is not among the bot's guilds, the first line is a warning that asks you to invite the bot to it. A wrong token stops Nostrum at start-up with `Authentication rejected, invalid token`. The bot then registers `/ping` and logs `Registered the /ping command in test guild 1100000000000000001.`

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

The tests feed the consumer the event structs Nostrum would deliver, and replace Discord's REST API, behind `Bot.Discord.Infrastructure.DiscordApi`, with a [Mox](https://hex.pm/packages/mox) mock, so Discord is mocked at the Nostrum boundary. The server client's tests, and the tests that run `/ping` through the consumer, the use case and the real client (one of them checks that the bot sends its API token), ping a local HTTP server started by [Bypass](https://hex.pm/packages/bypass) that answers like the server's `/api/ping`. Property tests written with StreamData run with them.
