defmodule Bot.DiscordSetup.TokenPrompt do
  @moduledoc """
  Gets the bot token from the developer. It is never shown: typed in a
  terminal, it is read with the input hidden; piped in, it is read from
  standard input as it is.
  """

  alias Bot.DiscordSetup.Terminal

  @doc """
  The token to check with Discord. `existing_token` is the one already in
  `.env`, if any, which the developer may keep.
  """
  @spec read(String.t() | nil, Terminal.t()) :: {:ok, String.t()} | {:error, String.t()}
  def read(_existing_token, %{interactive?: false} = terminal) do
    {:ok, terminal.ask.("")}
  end

  def read(_existing_token, terminal) do
    terminal.ask_secret.("Bot token (the input stays hidden): ")
  end
end
