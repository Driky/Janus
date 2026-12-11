defmodule Bot.Discord.Infrastructure.ConfirmCancelEventButton do
  @moduledoc """
  The handler of Yes, cancel it on the confirmation that the Cancel event
  button opens (`confirm_cancel_event:<event_id>`, see
  `Bot.Discord.Domain.SetupCard.cancel_confirmation/1`). A click asks the
  server to cancel the event for the Person who clicked, which it does
  only for one of the event's organizers, whatever their role in its
  Discord server, and is acknowledged with a deferred update (type 6) of
  the private confirmation it sits on. The confirmation then becomes a
  line saying the event is cancelled, with no button left
  (`Bot.Discord.Domain.SetupCard.cancelled/1`). The server records
  `EventCancelled`, from which the bot draws the forum post
  (`Bot.Discord.Infrastructure.EventCancelledHandler`).
  """

  @behaviour Bot.Discord.Infrastructure.ButtonHandler

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.SetupCard

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def acknowledgement(_interaction, _button_id), do: {:answer_later, %{type: 6}}

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def handle(interaction, button_id, {:resolved, _member, person}) do
    case server().cancel_event(ButtonId.event_id(button_id), %{person_id: person.person_id}) do
      {:ok, event} ->
        edit_reply(interaction, %{content: SetupCard.cancelled(event), components: []}, :done)

      # A draft the Person no longer organizes, or an event gone.
      {:error, :not_found} ->
        edit_reply(
          interaction,
          %{content: SetupCard.no_longer_available(), components: []},
          {:refused, :not_found}
        )
    end
  end

  defp edit_reply(interaction, edit, answer) do
    {:ok, _message} = discord_api().edit_interaction_response(interaction, edit)
    answer
  end

  defp server, do: Application.fetch_env!(:bot, :server)

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end
