defmodule Bot.Discord.Infrastructure.OpenEventViewButton do
  @moduledoc """
  The handler of the Details button on an event's status card
  (`open_event_view:<event_id>`, see `Bot.Discord.Domain.StatusCard`). A
  click reads the personal event view of the Person who clicked from the
  server and shows it on its Overview tab (see
  `Bot.Discord.Domain.OverviewTab`). The status card is public, so the
  click is acknowledged with a deferred private reply (type 5, flag 64),
  which is then edited to show the view
  (`Bot.Discord.Infrastructure.EventViewReply`), through the same edit
  the tab's Refresh redraws it with
  (`Bot.Discord.Infrastructure.RefreshEventViewButton`), so the tab
  carries its Refresh from the start.

  The reply says instead that the event is no longer available when
  there is no event the Person may see, and that the event could not be
  shown (`Bot.Discord.Domain.OverviewTab.not_shown/1`) when the server
  could not be reached or failed or the Person could not be resolved
  (`:unavailable`), the server refused (`:rejected`), or the bot crashed
  reading the view or drawing the tab (`:crashed`, logged without its
  arguments). Clicking again is safe: the view only reads. A reply
  Discord refuses, or whose call crashes, is logged.
  """

  @behaviour Bot.Discord.Infrastructure.ButtonHandler

  alias Bot.Discord.Application.ReadPersonalEventView
  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.OverviewTab
  alias Bot.Discord.Infrastructure.CommandHandler
  alias Bot.Discord.Infrastructure.EventViewReply

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def acknowledgement(_interaction, _button_id),
    do: {:answer_later, CommandHandler.deferred_private_response()}

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def handle(interaction, button_id, resolution) do
    event_id = ButtonId.event_id(button_id)

    EventViewReply.show(
      interaction,
      "button interaction #{interaction.id}",
      resolution,
      &ReadPersonalEventView.run(server(), event_id, &1),
      {OverviewTab.no_longer_available(), :not_found}
    )
  end

  defp server, do: Application.fetch_env!(:bot, :server)
end
