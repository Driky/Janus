defmodule Bot.Discord.Infrastructure.OpenListedEventSelect do
  @moduledoc """
  The handler of the dropdown under the event list (`open_listed_event`,
  tied to no event, see `Bot.Discord.Domain.EventList`), whose option
  picked carries the event's ID. A pick opens the picker's personal event
  view of that event on its Overview tab, in a new private reply, as
  Details and `/event view` open it
  (`Bot.Discord.Infrastructure.EventViewReply`), the list staying as it
  is: the pick is acknowledged with a deferred private reply (type 5,
  flag 64), which is then edited to show the view.
  """

  @behaviour Bot.Discord.Infrastructure.SelectHandler

  alias Bot.Discord.Application.ReadPersonalEventView
  alias Bot.Discord.Domain.EventId
  alias Bot.Discord.Domain.OverviewTab
  alias Bot.Discord.Infrastructure.CommandHandler
  alias Bot.Discord.Infrastructure.EventViewReply

  @impl Bot.Discord.Infrastructure.SelectHandler
  def acknowledgement(_interaction, _button_id),
    do: {:answer_later, CommandHandler.deferred_private_response()}

  @impl Bot.Discord.Infrastructure.SelectHandler
  def handle(interaction, _button_id, resolution) do
    EventViewReply.show(
      interaction,
      "dropdown interaction #{interaction.id}",
      resolution,
      &read(picked_event_id(interaction.data.values), &1),
      {OverviewTab.no_longer_available(), :not_found}
    )
  end

  # The bot posts one option per event, its ID the value, and Discord
  # sends the one picked; anything else names no event the bot listed.
  defp picked_event_id([value]), do: if(EventId.valid?(value), do: {:ok, value}, else: :none)
  defp picked_event_id(_values), do: :none

  # A value that is no event's ID is not sent to the server.
  defp read(:none, _person), do: {:error, :not_found}
  defp read({:ok, event_id}, person), do: ReadPersonalEventView.run(server(), event_id, person)

  defp server, do: Application.fetch_env!(:bot, :server)
end
