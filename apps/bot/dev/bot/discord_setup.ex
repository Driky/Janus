defmodule Bot.DiscordSetup do
  @moduledoc """
  The developer tool behind `mix discord.setup`: it asks for the bot token,
  checks it with Discord, picks the test guild and writes both to
  `apps/bot/.env`.

  It is not part of the bot. It lives in `dev/`, which compiles in dev and
  test only (see `mix.exs`), so the release holds none of it. It is a
  boundary of its own that uses no other part of the bot.
  """

  use Boundary, deps: [], exports: []

  alias Bot.DiscordSetup.DiscordApi
  alias Bot.DiscordSetup.EnvFile
  alias Bot.DiscordSetup.GuildChoice
  alias Bot.DiscordSetup.Terminal
  alias Bot.DiscordSetup.TokenPrompt

  @token_variable "DISCORD_BOT_TOKEN"
  @guild_variable "DISCORD_TEST_GUILD_ID"

  @typedoc """
  What the setup works with: the `.env` file to write, the terminal, the
  HTTP request to Discord and whether git ignores a path.
  """
  @type setup :: %{
          env_path: Path.t(),
          terminal: Terminal.t(),
          get: DiscordApi.get(),
          ignored?: (Path.t() -> boolean())
        }

  @doc """
  Runs the setup. It writes `.env` only once Discord has accepted the token,
  and returns the reason when it stops before.
  """
  @spec run(setup()) :: :ok | {:error, String.t()}
  def run(setup) do
    %{env_path: env_path, terminal: terminal, get: get} = setup
    content = ""

    with {:ok, token} <- TokenPrompt.read(nil, terminal),
         {:ok, _bot} <- DiscordApi.current_bot(get, token),
         {:ok, application_id} <- DiscordApi.current_application_id(get, token),
         {:ok, guild} <-
           GuildChoice.choose(
             %{
               fetch_guilds: fn -> DiscordApi.current_guilds(get, token) end,
               invite_url: DiscordApi.invite_url(application_id),
               current_guild_id: nil
             },
             terminal
           ) do
      settings = [{@token_variable, token}, {@guild_variable, guild.id}]
      EnvFile.write(env_path, EnvFile.merge(content, settings), setup.ignored?)
    end
  end
end
