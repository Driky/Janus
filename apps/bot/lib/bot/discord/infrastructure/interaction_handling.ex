defmodule Bot.Discord.Infrastructure.InteractionHandling do
  @moduledoc """
  Runs an interaction's handler.
  """

  alias Bot.Discord.Infrastructure.ActingPerson
  alias Nostrum.Struct.Interaction

  require Logger

  @doc "Runs the slash command `interaction` through its `handler`."
  @spec run_command(module(), Interaction.t()) :: :ok
  def run_command(handler, interaction) do
    case discord_api().create_interaction_response(
           interaction,
           handler.acknowledgement(interaction)
         ) do
      {:ok} ->
        handler.handle(interaction, ActingPerson.resolve(interaction))

      # Nostrum returns the body of a 200, which Discord sends instead of its
      # usual 204 when asked for the created response.
      {:ok, _body} ->
        handler.handle(interaction, ActingPerson.resolve(interaction))

      {:error, reason} ->
        Logger.error(
          "Could not acknowledge the /#{handler.definition().name} interaction " <>
            "#{interaction.id}: #{inspect(reason)}"
        )
    end
  end

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end
