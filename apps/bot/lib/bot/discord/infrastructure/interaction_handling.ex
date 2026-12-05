defmodule Bot.Discord.Infrastructure.InteractionHandling do
  @moduledoc """
  Runs an interaction's handler.
  """

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Infrastructure.ActingPerson
  alias Bot.Discord.Infrastructure.Crash
  alias Nostrum.Struct.Interaction

  require Logger

  @doc "Runs the button click `interaction`, on `button_id`, through its `handler`."
  @spec run_button(module(), Interaction.t(), ButtonId.t()) :: :ok
  def run_button(handler, interaction, button_id) do
    action = ButtonId.action(button_id)

    run(
      interaction,
      "button interaction #{interaction.id} (action #{action})",
      fn -> handler.acknowledgement(interaction, button_id) end,
      fn resolution -> handler.handle(interaction, button_id, resolution) end
    )
  end

  @doc "Runs the slash command `interaction` through its `handler`."
  @spec run_command(module(), Interaction.t()) :: :ok
  def run_command(handler, interaction) do
    name = handler.definition().name

    run(
      interaction,
      "/#{name} interaction #{interaction.id}",
      fn -> handler.acknowledgement(interaction) end,
      fn resolution -> handler.handle(interaction, resolution) end
    )
  end

  defp run(interaction, subject, acknowledgement, handle) do
    case acknowledge(interaction, acknowledgement) do
      :ok -> handle(interaction, subject, handle)
      {:not_acknowledged, why} -> Logger.error("Could not acknowledge the #{subject}: #{why}")
    end
  end

  # Discord may refuse the acknowledgement, and the call may also exit, as
  # one to Nostrum's rate limiter timing out does.
  defp acknowledge(interaction, acknowledgement) do
    case discord_api().create_interaction_response(interaction, acknowledgement.()) do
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

  # The handler may have answered before it crashed, and an interaction's
  # response is not known to be unedited, so nothing more is answered. The
  # crash is logged, without the arguments its stack frames carry (see
  # `Crash`), and the consumer's task goes on.
  defp handle(interaction, subject, handle) do
    handle.(ActingPerson.resolve(interaction))
  catch
    kind, reason ->
      crash = Crash.format_without_arguments(kind, reason, __STACKTRACE__)
      Logger.error("The handler of the #{subject} crashed: #{crash}")
  end

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end
