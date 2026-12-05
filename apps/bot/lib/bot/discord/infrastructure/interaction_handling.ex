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
    subject = "/#{handler.definition().name} interaction #{interaction.id}"

    case acknowledge(interaction, handler.acknowledgement(interaction)) do
      :ok ->
        handle(handler, interaction)

      {:not_acknowledged, why} ->
        Logger.error("Could not acknowledge the #{subject}: #{why}")
    end
  end

  # Discord may refuse the acknowledgement, and the call may also exit, as
  # one to Nostrum's rate limiter timing out does.
  defp acknowledge(interaction, acknowledgement) do
    case discord_api().create_interaction_response(interaction, acknowledgement) do
      {:ok} -> :ok
      # Nostrum returns the body of a 200, which Discord sends instead of its
      # usual 204 when asked for the created response.
      {:ok, _body} -> :ok
      {:error, reason} -> {:not_acknowledged, inspect(reason)}
    end
  catch
    kind, reason ->
      {:not_acknowledged, Crash.format_without_arguments(kind, reason, __STACKTRACE__)}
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
