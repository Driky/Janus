defmodule Bot.Discord.Infrastructure.CancelEventButton do
  @moduledoc """
  The handler of the Cancel event button on a setup card
  (`cancel_event:<event_id>`, see `Bot.Discord.Domain.SetupCard`).
  Cancelling is public and cannot be undone, so a click cancels nothing:
  it is acknowledged with a deferred private reply (type 5, flag 64), then
  reads the event for the Person who clicked and edits the reply into the
  confirmation (`Bot.Discord.Domain.SetupCard.cancel_confirmation/1`),
  which names the event and carries Yes, cancel it, which cancels it
  (`Bot.Discord.Infrastructure.ConfirmCancelEventButton`), and Keep it
  (`Bot.Discord.Infrastructure.KeepEventButton`).
  """

  @behaviour Bot.Discord.Infrastructure.ButtonHandler

  alias Bot.Discord.Application.ReadEvent
  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.SetupCard
  alias Bot.Discord.Infrastructure.ButtonRow
  alias Bot.Discord.Infrastructure.CommandHandler
  alias Bot.Discord.Infrastructure.DiscordCall

  require Logger

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def acknowledgement(_interaction, _button_id),
    do: {:answer_later, CommandHandler.deferred_private_response()}

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def handle(interaction, button_id, {:resolved, _member, person}) do
    case ReadEvent.run(server(), ButtonId.event_id(button_id), person) do
      {:ok, event} ->
        confirmation = SetupCard.cancel_confirmation(event)

        edit_reply(
          interaction,
          %{
            content: confirmation.content,
            components: ButtonRow.components(confirmation.controls)
          },
          :done
        )

      # A draft the Person no longer organizes, or an event gone.
      {:error, :not_found} ->
        edit_reply(
          interaction,
          %{content: SetupCard.no_longer_available()},
          {:refused, :not_found}
        )
    end
  end

  defp edit_reply(interaction, edit, answer) do
    case DiscordCall.guarded(fn -> discord_api().edit_interaction_response(interaction, edit) end) do
      {:ok, _message} ->
        answer

      {:error, why} ->
        Logger.error(
          "Could not edit the private reply of the button interaction #{interaction.id} " <>
            "that asks to confirm a cancel: #{inspect(why)}"
        )

        {:answer_failed, answer}

      {:crashed, crash} ->
        Logger.error(
          "The call to Discord that edits the private reply of the button interaction " <>
            "#{interaction.id} that asks to confirm a cancel crashed, so whether Discord got " <>
            "it is unknown: " <> crash
        )

        {:answer_unknown, answer}
    end
  end

  defp server, do: Application.fetch_env!(:bot, :server)

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end
