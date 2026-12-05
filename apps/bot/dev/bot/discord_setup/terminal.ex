defmodule Bot.DiscordSetup.Terminal do
  @moduledoc """
  What `mix discord.setup` needs from the terminal, as a map of functions
  so tests can pass their own.
  """

  @typedoc """
  - `interactive?`: whether standard input is a terminal (not a pipe or a
    file).
  - `info`: prints a line.
  - `ask`: prints a prompt and reads a line, without its line ending, or
    `:eof` when standard input is closed.
  - `ask_secret`: prints a prompt and reads a line without showing what is
    typed, or explains why it cannot.
  """
  @type t :: %{
          interactive?: boolean(),
          info: (String.t() -> :ok),
          ask: (String.t() -> String.t() | :eof),
          ask_secret: (String.t() -> {:ok, String.t()} | {:error, String.t()})
        }

  @doc """
  Whether the answer to a `[Y/n]` question declines. Anything else, Enter
  and a closed standard input included, takes the default: yes.
  """
  @spec declined?(String.t() | :eof) :: boolean()
  def declined?(answer) when is_binary(answer), do: String.downcase(answer) in ["n", "no"]
  def declined?(:eof), do: false
end
