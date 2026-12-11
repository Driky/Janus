defmodule Bot.Discord.Infrastructure.ConfirmAttendanceButton do
  @moduledoc """
  The handler of the Going button on an event's status card
  (`confirm_attendance:<event_id>`, see `Bot.Discord.Domain.StatusCard`).
  """

  @behaviour Bot.Discord.Infrastructure.ButtonHandler

  alias Bot.Discord.Domain.AttendanceReply
  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Infrastructure.CommandHandler

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def acknowledgement(_interaction, _button_id),
    do: {:answer_later, CommandHandler.deferred_private_response()}

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def handle(interaction, button_id, {:resolved, _member, person}) do
    :ok = server().confirm_attendance(ButtonId.event_id(button_id), person.person_id)

    {:ok, _message} =
      discord_api().edit_interaction_response(interaction, %{content: AttendanceReply.going()})

    :done
  end

  defp server, do: Application.fetch_env!(:bot, :server)

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end
