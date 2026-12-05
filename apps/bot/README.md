# apps/bot

The Discord bot: its own Mix project and release, built on [Nostrum](https://hex.pm/packages/nostrum) 0.10.4. It holds no state and will reach the server only over HTTP, through the generated Elixir client in `packages/client_ex`. See [Stack](../../docs/design.md#stack) and [Bot and server communication](../../docs/design.md#bot-and-server-communication).

So far it connects to Discord and logs that it is ready, with the guilds (Discord servers) it is in.

## Layers

The bot is the Discord Integration bounded context, `Bot.Discord`, split like every context of the server into three layers checked at compile time by [boundary](https://hex.pm/packages/boundary):

| Layer | Module | May use |
| --- | --- | --- |
| Domain | `Bot.Discord.Domain` | Nothing outside itself and Elixir's standard library |
| Application | `Bot.Discord.Application` | Domain |
| Infrastructure | `Bot.Discord.Infrastructure` | Domain, Application and libraries such as Nostrum |

Put a module under the layer it belongs to (the Nostrum consumer is `Bot.Discord.Infrastructure.Consumer`). A call the table does not allow fails `mix compile`, and so `mix test`. `Bot.Application` is the composition root and may call `Bot.Discord` and what it exports. It also names the context's processes to supervise, such as the consumer, without the context exporting them: boundary checks calls, not module names used as values (its `aliases` check is off), so this compiles, and only the composition root may do it. Domain and Application are strict, so they reach no library outside Elixir's standard library (`Logger` counts as one); to allow one, list it in that layer's `deps` and in `Bot.Discord`'s.

Developer tools that the bot never runs live in `dev/`, which compiles in dev and test only, outside `Bot.Discord`: `mix discord.setup` is the boundary `Bot.DiscordSetup`, which uses no other part of the bot.

## Configuration

Settings come from environment variables, read in `config/runtime.exs`. Never commit them. `mix discord.setup` writes the two below to `apps/bot/.env`, which git ignores (see [Create a bot and a test guild](#create-a-bot-and-a-test-guild)).

| Variable | Required | Meaning |
| --- | --- | --- |
| `DISCORD_BOT_TOKEN` | Yes | The bot's token, from the Bot tab of the application in the Discord Developer Portal |
| `DISCORD_TEST_GUILD_ID` | No | The ID of the guild (Discord server) you test the bot in. When set, the bot logs whether it reached that guild |

Without `DISCORD_BOT_TOKEN` the bot refuses to start and says which variable is missing. Tests need neither variable: Nostrum does not start in the test environment, so tests use no token and no network.

## Create a bot and a test guild

Do these steps once, in the browser and the Discord app. `mix discord.setup` then stores the token and the test guild for you.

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

If the test guild is not among the bot's guilds, the first line is a warning that asks you to invite the bot to it. A wrong token stops Nostrum at start-up with `Authentication rejected, invalid token`.

## Test

```bash
mix test
```

The tests feed the consumer the event structs Nostrum would deliver, so Discord is mocked at the Nostrum boundary. Property tests written with StreamData run with them.
