defmodule Bot.Discord.Infrastructure.DiscordApi do
  @moduledoc """
  The calls the bot makes to Discord's REST API, and the reads of what
  Nostrum's cache keeps of Discord: the consumer, the button router, the
  button handlers and `ActingMember` all go through it, never through
  Nostrum directly. `NostrumApi` makes them through Nostrum; the tests
  replace it with a mock (see `config/config.exs`), since Nostrum does not
  run in tests.
  """

  alias Nostrum.Struct.ApplicationCommand
  alias Nostrum.Struct.Guild
  alias Nostrum.Struct.Interaction
  alias Nostrum.Struct.Message

  @type commands :: [ApplicationCommand.application_command_map()]
  @type api_error :: {:error, term()}

  @doc """
  The guild as Nostrum's guild cache keeps it, roles and owner included,
  without a request: the gateway's guild events keep it current. Not found
  when the cache does not hold it.
  """
  @callback cached_guild(guild_id :: pos_integer()) :: {:ok, Guild.t()} | {:error, :not_found}

  @doc """
  The guild as Discord's REST API describes it (`GET /guilds/{guild.id}`),
  roles and owner included: for a guild the cache does not hold.
  """
  @callback fetch_guild(guild_id :: pos_integer()) :: {:ok, Guild.t()} | api_error()

  @doc """
  The bot's own application as Discord describes it (`GET
  /applications/@me`), the JSON object decoded with string keys.
  """
  @callback fetch_application() :: {:ok, map()} | api_error()

  @doc "Replaces the application's commands in one guild with `commands`."
  @callback bulk_overwrite_guild_commands(
              application_id :: pos_integer(),
              guild_id :: pos_integer(),
              commands()
            ) :: {:ok, [map()]} | api_error()

  @doc "Replaces the application's global commands with `commands`."
  @callback bulk_overwrite_global_commands(application_id :: pos_integer(), commands()) ::
              {:ok, [map()]} | api_error()

  @doc """
  Answers an interaction for the first time. Discord answers with no body
  (204), or with the created response (200) when asked for it.
  """
  @callback create_interaction_response(Interaction.t(), response :: map()) ::
              {:ok} | {:ok, map()} | api_error()

  @doc "Replaces the answer already given to an interaction."
  @callback edit_interaction_response(Interaction.t(), response :: map()) ::
              {:ok, Message.t()} | api_error()
end
