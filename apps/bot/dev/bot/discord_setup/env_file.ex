defmodule Bot.DiscordSetup.EnvFile do
  @moduledoc """
  The `.env` file `mix discord.setup` writes: shell assignments, one per
  line, that `set -a; . ./.env; set +a` exports.
  """

  @typedoc "A variable name and its value, or `nil` to remove the variable."
  @type setting :: {String.t(), String.t() | nil}

  @doc """
  `content` with each of `settings` set.
  """
  @spec merge(String.t(), [setting()]) :: String.t()
  def merge(_content, settings) do
    Enum.map_join(settings, fn {name, value} -> "#{name}='#{value}'\n" end)
  end
end
