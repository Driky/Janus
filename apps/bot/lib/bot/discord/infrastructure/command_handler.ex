defmodule Bot.Discord.Infrastructure.CommandHandler do
  @moduledoc """
  Answers one slash command.
  """

  alias Bot.Discord.Infrastructure.ActingPerson
  alias Nostrum.Struct.Interaction

  @doc "The command as it is registered with Discord, its name included."
  @callback definition() :: map()

  @doc "The interaction response to send first, within Discord's 3 seconds."
  @callback acknowledgement(Interaction.t()) :: map()

  @doc "The command's work, once it is acknowledged and the acting Person resolved."
  @callback handle(Interaction.t(), ActingPerson.resolution()) :: :ok
end
