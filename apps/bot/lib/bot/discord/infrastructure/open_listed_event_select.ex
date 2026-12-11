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

  The list was a snapshot, and Discord hands back whatever the pick
  carries: a value that is no event ID, which the bot never posts and so
  does not send to the server, an event of another Discord server, or
  one the server finds the Person may no longer see is answered that the
  event is no longer available
  (`Bot.Discord.Domain.OverviewTab.no_longer_available/0`), ending
  refused as `:not_found`, as Details answers an event gone. The server
  failing or refusing, the Person unresolved or a crash get Details'
  answers (`Bot.Discord.Domain.OverviewTab.not_shown/1`).
  """

  @behaviour Bot.Discord.Infrastructure.SelectHandler

  alias Bot.Discord.Application.ReadPersonalEventView
  alias Bot.Discord.Domain.EventId
  alias Bot.Discord.Domain.OverviewTab
  alias Bot.Discord.Infrastructure.ActingMember
  alias Bot.Discord.Infrastructure.CommandHandler
  alias Bot.Discord.Infrastructure.EventViewReply

  @impl Bot.Discord.Infrastructure.SelectHandler
  def acknowledgement(_interaction, _button_id),
    do: {:answer_later, CommandHandler.deferred_private_response()}

  @impl Bot.Discord.Infrastructure.SelectHandler
  def handle(interaction, _button_id, resolution) do
    %{server_id: server_id} = ActingMember.ids(interaction)

    EventViewReply.show(
      interaction,
      "dropdown interaction #{interaction.id}",
      resolution,
      &read(picked_event_id(interaction.data.values), server_id, &1),
      {OverviewTab.no_longer_available(), :not_found}
    )
  end

  # The bot posts one option per event, its ID the value, and Discord
  # sends the one picked; anything else names no event the bot listed.
  defp picked_event_id([value]), do: if(EventId.valid?(value), do: {:ok, value}, else: :none)
  defp picked_event_id(_values), do: :none

  # A value that is no event's ID is not sent to the server.
  defp read(:none, _server_id, _person), do: {:error, :not_found}

  # The list holds the events of the Discord server it was run in, so an
  # event of another, which the member may see as anyone sees a
  # published event, is no event it listed.
  defp read({:ok, event_id}, server_id, person) do
    case ReadPersonalEventView.run(server(), event_id, person) do
      {:ok, %{event: %{discord_server_id: ^server_id}} = view} -> {:ok, view}
      {:ok, _elsewhere} -> {:error, :not_found}
      {:error, reason} -> {:error, reason}
    end
  end

  defp server, do: Application.fetch_env!(:bot, :server)
end
