defmodule Bot.Discord.Infrastructure.InteractionHandling do
  @moduledoc """
  Runs an interaction's handler.
  """

  alias Bot.Discord.Infrastructure.ActingPerson
  alias Nostrum.Struct.Interaction

  @doc "Runs the slash command `interaction` through its `handler`."
  @spec run_command(module(), Interaction.t()) :: :ok
  def run_command(handler, interaction) do
    {:ok} =
      discord_api().create_interaction_response(interaction, handler.acknowledgement(interaction))

    handler.handle(interaction, ActingPerson.resolve(interaction))
  end

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end
