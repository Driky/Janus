defmodule Bot.Discord.Infrastructure.InteractionHandling do
  @moduledoc """
  Runs an interaction's handler.
  """

  alias Bot.Discord.Infrastructure.ActingPerson
  alias Bot.Discord.Infrastructure.Crash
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
        handle(handler, interaction)

      # Nostrum returns the body of a 200, which Discord sends instead of its
      # usual 204 when asked for the created response.
      {:ok, _body} ->
        handle(handler, interaction)

      {:error, reason} ->
        Logger.error(
          "Could not acknowledge the /#{handler.definition().name} interaction " <>
            "#{interaction.id}: #{inspect(reason)}"
        )
    end
  end

  defp handle(handler, interaction) do
    handler.handle(interaction, ActingPerson.resolve(interaction))
  catch
    kind, reason ->
      crash = Crash.format_without_arguments(kind, reason, __STACKTRACE__)

      Logger.error(
        "The handler of the /#{handler.definition().name} interaction #{interaction.id} " <>
          "crashed: #{crash}"
      )
  end

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end
