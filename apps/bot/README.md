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

## Configuration

Settings come from environment variables, read in `config/runtime.exs`. Never commit them.

| Variable | Required | Meaning |
| --- | --- | --- |
| `DISCORD_BOT_TOKEN` | Yes | The bot's token, from the Bot tab of the application in the Discord Developer Portal |
| `DISCORD_TEST_GUILD_ID` | No | The ID of the guild you test the bot in. When set, the bot logs whether it reached that guild |

Without `DISCORD_BOT_TOKEN` the bot refuses to start and says which variable is missing. Tests need neither variable: Nostrum does not start in the test environment, so tests use no token and no network.

## Create a bot and a test guild

1. In the [Discord Developer Portal](https://discord.com/developers/applications), create an application. On its Bot tab, reset the token and copy it into `DISCORD_BOT_TOKEN`.
2. Create a Discord server to test in, or use one you manage.
3. On the application's OAuth2 tab, use the URL generator with the `bot` scope, open the generated URL and add the bot to that server.
4. In Discord, turn on Developer Mode (User Settings, Advanced), right-click the server and copy its ID into `DISCORD_TEST_GUILD_ID`.

## Run

From `apps/bot`, with the variables exported:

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
