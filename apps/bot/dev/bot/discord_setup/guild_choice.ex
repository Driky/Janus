defmodule Bot.DiscordSetup.GuildChoice do
  @moduledoc """
  Picks the test guild among the guilds the bot is in, asking the developer.
  """

  alias Bot.DiscordSetup.DiscordApi
  alias Bot.DiscordSetup.Terminal

  @typedoc """
  Where the guilds come from: `fetch_guilds` lists them, `invite_url` adds
  the bot to one, and `current_guild_id` is the test guild already in
  `.env`, if any.
  """
  @type source :: %{
          fetch_guilds: (-> {:ok, [DiscordApi.guild()]} | {:error, String.t()}),
          invite_url: String.t(),
          current_guild_id: String.t() | nil
        }

  @doc """
  The chosen test guild, or `nil` when the developer skips it.
  """
  @spec choose(source(), Terminal.t()) :: {:ok, DiscordApi.guild() | nil} | {:error, String.t()}
  def choose(source, terminal) do
    {:ok, [guild]} = source.fetch_guilds.()
    confirm(guild, terminal)
  end

  defp confirm(guild, terminal) do
    case terminal.ask.("Use #{label(guild)} as the test guild? [Y/n] ") do
      no when no in ["n", "N", "no"] -> {:ok, nil}
      _yes -> {:ok, guild}
    end
  end

  defp label(guild), do: "#{guild.name} (#{guild.id})"
end
