defmodule Bot.DiscordSetup.TokenPrompt do
  @moduledoc """
  Gets the bot token from the developer. It is never shown: typed in a
  terminal, it is read with the input hidden; piped in, it is read from
  standard input, and replaces any token already in `.env`.
  """

  alias Bot.DiscordSetup.Terminal

  @doc """
  The token to check with Discord. `existing_token` is the one already in
  `.env`, if any, which the developer may keep.
  """
  @spec read(String.t() | nil, Terminal.t()) :: {:ok, String.t()} | {:error, String.t()}
  def read(_existing_token, %{interactive?: false} = terminal) do
    case terminal.ask.("") do
      :eof -> present("")
      piped -> present(piped)
    end
  end

  def read(none, terminal) when none in [nil, ""], do: ask_new_token(terminal)

  def read(existing_token, terminal) do
    answer = terminal.ask.(".env already holds a bot token. Keep it? [Y/n] ")

    if Terminal.declined?(answer), do: ask_new_token(terminal), else: {:ok, existing_token}
  end

  defp ask_new_token(terminal) do
    with {:ok, typed} <- terminal.ask_secret.("Bot token (the input stays hidden): ") do
      present(typed)
    end
  end

  defp present(given) do
    case String.trim(given) do
      "" -> {:error, "No bot token was given, so nothing was written."}
      token -> {:ok, token}
    end
  end
end
