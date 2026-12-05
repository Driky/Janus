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

    with :ok <- EnvFile.check_ignored(env_path, setup.ignored?),
         {:ok, content} <- read_env(env_path),
         {:ok, token} <- TokenPrompt.read(EnvFile.value(content, @token_variable), terminal),
         {:ok, bot} <- DiscordApi.current_bot(get, token),
         :ok <- terminal.info.("Discord accepted the token of the bot #{bot.username}."),
         {:ok, guild} <-
           choose_guild(get, token, EnvFile.value(content, @guild_variable), terminal),
         settings = [{@token_variable, token}, {@guild_variable, guild_id(guild)}],
         :ok <- EnvFile.write(env_path, EnvFile.merge(content, settings), setup.ignored?) do
      terminal.info.(how_to_run(env_path))
    end
  end

  defp choose_guild(get, token, current_guild_id, terminal) do
    with {:ok, application_id} <- DiscordApi.current_application_id(get, token) do
      source = %{
        fetch_guilds: fn -> DiscordApi.current_guilds(get, token) end,
        invite_url: DiscordApi.invite_url(application_id),
        current_guild_id: current_guild_id
      }

      GuildChoice.choose(source, terminal)
    end
  end

  defp how_to_run(env_path) do
    """
    Wrote #{env_path}, readable by you only.

    To run the bot, load it into your shell from apps/bot:

      set -a; . ./.env; set +a

    then start the bot:

      mix run --no-halt
    """
  end

  defp guild_id(nil = _skipped), do: nil
  defp guild_id(guild), do: guild.id

  # A missing .env is an empty one: the first run creates it.
  defp read_env(env_path) do
    case File.read(env_path) do
      {:ok, content} -> {:ok, content}
      {:error, :enoent} -> {:ok, ""}
      {:error, reason} -> {:error, "Could not read #{env_path}: #{:file.format_error(reason)}"}
    end
  end
end
