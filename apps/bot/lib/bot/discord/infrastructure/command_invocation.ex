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

  @doc """
  The command run as a member types it, without its slash or options:
  `"ping"`, or `"event new"` for a subcommand.
  """
  @spec name(ApplicationCommandInteractionData.t()) :: String.t()
  def name(%ApplicationCommandInteractionData{name: name} = data),
    do: Enum.join([name | List.wrap(subcommand(data))], " ")
end
