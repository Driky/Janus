defmodule Bot.Discord.Infrastructure.OpenDatesTabButton do
  @moduledoc """
  The handler of the Vote button on an event's status card
  (`open_dates_tab:<event_id>`, see `Bot.Discord.Domain.StatusCard`).
  """

  @behaviour Bot.Discord.Infrastructure.ButtonHandler

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Infrastructure.CommandHandler
  alias Bot.Discord.Infrastructure.DatesTabDrawing

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def acknowledgement(_interaction, _button_id),
    do: {:answer_later, CommandHandler.deferred_private_response()}

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def handle(interaction, button_id, {:resolved, _member, person}) do
    {:ok, edit} = DatesTabDrawing.edit(interaction, ButtonId.event_id(button_id), person)
    {:ok, _message} = discord_api().edit_interaction_response(interaction, edit)
    :done
  end

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end
