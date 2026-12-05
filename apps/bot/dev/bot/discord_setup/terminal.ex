defmodule Bot.DiscordSetup.Terminal do
  @moduledoc """
  What `mix discord.setup` needs from the terminal, as a map of functions
  so tests can pass their own. `system/0` is the real one.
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

  @doc """
  The terminal the task runs in, through standard input and output.

  Mix runs Erlang with `-noshell`, where standard input is in cooked mode:
  the terminal itself echoes what is typed, and `:io.get_password/0` returns
  `{:error, :enotsup}`. `ask_secret` first switches standard input to raw
  mode (OTP 26 and later), where Erlang reads each key itself, so
  `:io.get_password/0` can hide them; then it turns echo back on, so the
  answers asked after it show as they are typed. If raw mode or hidden input
  is not available, it refuses rather than read the token visibly.
  """
  @spec system() :: t()
  def system do
    %{
      interactive?: stdin_terminal?(),
      info: &IO.puts/1,
      ask: &ask_line/1,
      ask_secret: &ask_hidden/1
    }
  end

  # The stdin option, true when standard input is a terminal, exists since
  # OTP 26.
  defp stdin_terminal? do
    case :io.getopts(:standard_io) do
      options when is_list(options) -> Keyword.get(options, :stdin, false)
      {:error, _reason} -> false
    end
  end

  defp ask_line(prompt) do
    case IO.gets(prompt) do
      line when is_binary(line) -> String.trim_trailing(line, "\n")
      _eof_or_error -> :eof
    end
  end

  defp ask_hidden(prompt) do
    with :ok <- raw_input() do
      IO.write(prompt)
      read_hidden()
    end
  end

  # Where raw mode is not available, standard input stays as it was and
  # :io.get_password/0 reports it.
  defp raw_input do
    case :shell.start_interactive({:noshell, :raw}) do
      :ok -> echo_on()
      {:error, :already_started} -> :ok
    end
  end

  defp echo_on do
    case :io.setopts(echo: true) do
      :ok -> :ok
      {:error, reason} -> no_hidden_input(reason)
    end
  end

  defp read_hidden do
    case :io.get_password() do
      {:error, reason} ->
        no_hidden_input(reason)

      typed ->
        IO.write("\n")
        {:ok, IO.chardata_to_string(typed)}
    end
  end

  defp no_hidden_input(reason) do
    {:error,
     """
     This terminal cannot hide what is typed (#{inspect(reason)}), and the \
     token must not show on screen. Pipe it on standard input instead, for \
     example from a password manager's command line:

       <command that prints the token> | mix discord.setup\
     """}
  end
end
