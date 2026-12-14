defmodule Bot.Discord.Infrastructure.NostrumBot do
  @moduledoc """
  Nostrum's bot, `Nostrum.Bot`, as the bot's supervisor starts it: since
  Nostrum 0.11 nothing connects to Discord until an application
  supervises a bot, with the consumer its gateway events go to
  (`Bot.Discord.Infrastructure.Consumer`), the gateway intents it asks
  for, and its token.

  The token is the `:bot` application's `:discord_bot_token` (from
  `DISCORD_BOT_TOKEN`, see `config/runtime.exs`), handed to Nostrum as a
  function, so that it shows in no stack trace. Nostrum names the bot by
  the user ID in the token.

  One bot runs, so Nostrum finds it for every call, whichever process
  makes it: the domain event handlers and the status card edits call
  Discord from outside the consumer's processes, and name no bot.
  """

  alias Bot.Discord.Infrastructure.Consumer

  @doc "The options Nostrum's bot starts with."
  @spec options() :: Nostrum.Bot.bot_options()
  def options do
    %{
      consumer: Consumer,
      # READY and the guild events need only the guilds intent.
      intents: [:guilds],
      wrapped_token: fn -> Application.fetch_env!(:bot, :discord_bot_token) end
    }
  end

  @doc "Nostrum's bot with `options/0`, as a child of the bot's supervisor."
  @spec child_spec(term()) :: Supervisor.child_spec()
  def child_spec(_argument), do: Nostrum.Bot.child_spec(options())
end
