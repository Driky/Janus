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
  def merge(content, settings) do
    settings
    |> Enum.reduce(lines(content), &set/2)
    |> Enum.map_join(&(&1 <> "\n"))
  end

  # The lines of the file, without the empty string that splitting leaves
  # after its final line ending.
  defp lines(content) do
    lines = String.split(content, "\n")

    case List.last(lines) do
      "" -> Enum.drop(lines, -1)
      _not_empty -> lines
    end
  end

  defp set({name, nil}, lines), do: Enum.reject(lines, &assigns?(&1, name))

  # Replaces the lines that assign the variable, or adds one at the end.
  defp set({name, value}, lines) do
    assignment = "#{name}=#{quote_value(value)}"

    if Enum.any?(lines, &assigns?(&1, name)) do
      Enum.map(lines, &if(assigns?(&1, name), do: assignment, else: &1))
    else
      lines ++ [assignment]
    end
  end

  # Also matches the assignment a developer may write by hand, indented or
  # behind `export`.
  defp assigns?(line, name) do
    line
    |> String.trim_leading()
    |> String.replace_prefix("export ", "")
    |> String.trim_leading()
    |> String.starts_with?(name <> "=")
  end

  # Inside single quotes the shell takes every character as it is, except
  # the closing quote. A quote in the value closes the quoted part, adds an
  # escaped quote and opens a new quoted part: ' becomes '\''.
  defp quote_value(value) do
    "'" <> String.replace(value, "'", ~S('\'')) <> "'"
  end
end
