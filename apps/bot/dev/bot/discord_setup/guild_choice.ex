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
    case source.fetch_guilds.() do
      {:ok, []} -> invite(source, terminal)
      {:ok, [guild]} -> confirm(guild, terminal)
      {:ok, guilds} -> pick(guilds, source.current_guild_id, terminal)
      {:error, message} -> {:error, message}
    end
  end

  defp invite(source, terminal) do
    terminal.info.("""
    The bot is in no server yet. Open this link, pick your test server and \
    authorize the bot:

      #{source.invite_url}
    """)

    case terminal.ask.("Press Enter once the bot is in your server, or s to skip: ") do
      skip when skip in ["s", :eof] -> {:ok, nil}
      _joined -> choose(source, terminal)
    end
  end

  defp confirm(guild, terminal) do
    case terminal.ask.("Use #{label(guild)} as the test guild? [Y/n] ") do
      no when no in ["n", "N", "no"] -> {:ok, nil}
      _yes -> {:ok, guild}
    end
  end

  defp pick(guilds, current_guild_id, terminal) do
    terminal.info.("The bot is in #{length(guilds)} servers:")

    guilds
    |> Enum.with_index(1)
    |> Enum.each(fn {guild, number} -> terminal.info.("  #{number}. #{label(guild)}") end)

    default = Enum.find(guilds, &(&1.id == current_guild_id))
    ask_number(guilds, default, terminal)
  end

  defp ask_number(guilds, default, terminal) do
    case terminal.ask.(pick_prompt(default)) do
      enter when enter in ["", :eof] ->
        {:ok, default}

      "s" ->
        {:ok, nil}

      answer ->
        case listed_guild(guilds, answer) do
          {:ok, guild} ->
            {:ok, guild}

          :error ->
            terminal.info.("#{answer} is not one of the numbers listed.")
            ask_number(guilds, default, terminal)
        end
    end
  end

  defp listed_guild(guilds, answer) do
    case Integer.parse(answer) do
      {number, ""} when number in 1..length(guilds)//1 -> {:ok, Enum.at(guilds, number - 1)}
      _not_listed -> :error
    end
  end

  defp pick_prompt(nil = _default), do: "Test guild number, or Enter to skip: "

  defp pick_prompt(default) do
    "Test guild number, Enter for #{label(default)}, or s to skip: "
  end

  defp label(guild), do: "#{guild.name} (#{guild.id})"
end
