defmodule Bot.Discord.Infrastructure.CommandInvocation do
  @moduledoc """
  What a slash command interaction says was run: the command, and for a
  command with subcommands, such as `/event new`, the subcommand, which
  Discord sends as the command's one option (option type 1) under the
  command's one name. The consumer finds a command's handler by both, and
  the logs name both.
  """

  alias Nostrum.Struct.ApplicationCommandInteractionData

  # Discord's option type for a subcommand.
  @subcommand 1

  @doc "The option type of a subcommand, in a command's definition as in its interaction."
  @spec subcommand_type() :: 1
  def subcommand_type, do: @subcommand

  @doc """
  The subcommand run, or nil for a command run without one, and for data
  that is no command's at all.
  """
  @spec subcommand(term()) :: String.t() | nil
  def subcommand(%ApplicationCommandInteractionData{
        options: [%{type: @subcommand, name: subcommand}]
      })
      when is_binary(subcommand),
      do: subcommand

  # The interaction log names whatever the interaction holds, so anything
  # else, a subcommand name that is not a string included, is a command run
  # without one, never a crash.
  def subcommand(_data), do: nil

  # Discord's option type for a group of subcommands.
  @subcommand_group 2

  @doc """
  The option an autocomplete is for, as `{path, name}`: the subcommand
  groups and subcommand it sits in, from the top, `[]` for an option of
  the command itself, and its name; nil when no option of `data` is
  focused. Never its value, what the member typed.
  """
  @spec focused_option(term()) :: {[String.t()], String.t()} | nil
  def focused_option(%{options: options}) when is_list(options), do: focused(options, [])
  def focused_option(_data), do: nil

  defp focused(options, path) do
    Enum.find_value(options, fn
      %{type: type, name: name, options: nested} when type in [@subcommand, @subcommand_group] ->
        focused(nested || [], path ++ [name])

      %{focused: true, name: name} ->
        {path, name}

      _option ->
        nil
    end)
  end

  @doc """
  Whether the command `definition` marks the option at `{path, name}`
  (as `focused_option/1` gives it) for autocomplete.
  """
  @spec autocompletes?(map(), {[String.t()], String.t()}) :: boolean()
  def autocompletes?(definition, {path, name}) do
    definition
    |> Map.get(:options, [])
    |> options_at(path)
    |> Enum.any?(&match?(%{name: ^name, autocomplete: true}, &1))
  end

  defp options_at(options, []), do: options

  defp options_at(options, [level | path]) do
    case Enum.find(options, &match?(%{name: ^level}, &1)) do
      %{options: nested} -> options_at(nested, path)
      _none -> []
    end
  end

  # Discord caps a command's name, and a subcommand's, at 32 characters.
  @name_cap 32

  @doc """
  The command run in `data` as a member types it, without its slash or
  options (`"ping"`, or `"event new"` for a subcommand), quoted for a log
  line; see `logged_name/2`.
  """
  @spec logged_name(ApplicationCommandInteractionData.t()) :: String.t()
  def logged_name(%ApplicationCommandInteractionData{name: command} = data),
    do: logged_name(command, subcommand(data))

  @doc """
  The command `command`, run with the subcommand `subcommand` (nil for
  none), as a member types it, without its slash or options, quoted for a
  log line. The gateway's word is not taken for either: the line gets at
  most as much of them as Discord allows, and a command name that is not a
  string is quoted as it is.
  """
  @spec logged_name(term(), String.t() | nil) :: String.t()
  def logged_name(command, subcommand) when is_binary(command) and is_binary(subcommand),
    do: inspect("#{command} #{subcommand}", printable_limit: 2 * @name_cap + 1, limit: 10)

  def logged_name(command, _no_subcommand),
    do: inspect(command, printable_limit: @name_cap, limit: 10)
end
