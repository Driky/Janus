This is a Discord bot written using Nostrum, with no Phoenix and no Ecto.

The Elixir, Mix and test guidelines it shares with the server are in [docs/agents/elixir.md](../../docs/agents/elixir.md).

## Project guidelines

- The gate is the lefthook pre-push hook, which CI runs too. Run the bot's checks, and those of the generated client in `packages/client_ex`, by hand from the repository root with `vp exec lefthook run pre-push --force --job bot`, and fix whatever fails
- The bot is the Discord Integration bounded context, `Bot.Discord`, in three layers that boundary checks at compile time: `Domain` uses nothing outside itself, `Application` may use `Domain` only, and `Infrastructure` may use both and libraries such as Nostrum. `Domain` and `Application` reach no library outside Elixir's standard library, and `Logger` counts as one. A wrong-way call fails `mix compile`, and so `mix test`. The README's "Layers" section says where a module goes and how to allow a library
- The bot holds no state of its own and reaches the server only over HTTP, through the Elixir client in `packages/client_ex`, a path dependency: it shares no other code with the server. Only `Bot.Discord.Infrastructure.ServerClient` calls the client, as the implementation of the `Bot.Discord.Application.Server` port, and it passes the base URL from `SERVER_BASE_URL` and the API token from `SERVER_API_TOKEN` in the operation's options
- Discord's REST API is reached through `Bot.Discord.Infrastructure.DiscordApi`, which `config/config.exs` wires to Nostrum and, in tests, to a Mox mock, as it does the server port
- To add a button, add its action, its handler and whether it is tied to an event (`:event` or `:no_event`) to the route table of `Bot.Discord.Infrastructure.ButtonRouter`. Never rename an action or change its meaning or its tie once a button carrying it has been posted, since messages keep their buttons' custom IDs, and take one out of the table only to retire it on purpose: its buttons then get the "no longer works" reply. The README's "Buttons" section has the format and the rule
- Nostrum does not start in tests, so they need no token and no network: they feed the consumer the event structs Nostrum would deliver
- Settings and secrets come from environment variables read in `config/runtime.exs`, never from the repository. The README's "Configuration" section lists them. `mix discord.setup` writes the Discord ones to the gitignored `apps/bot/.env`
- Developer tools the bot never runs, such as `mix discord.setup`, live in `dev/`, which compiles in dev and test only and so stays out of the release. They form their own boundary, `Bot.DiscordSetup`, outside the three layers
