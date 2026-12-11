defmodule Bot.Discord.Infrastructure.OpenListedEventSelect do
  @moduledoc """
  The handler of the dropdown under the event list (`open_listed_event`,
  tied to no event, see `Bot.Discord.Domain.EventList`), whose option
  picked carries the event's ID. A pick opens the picker's personal event
  view of that event on its Overview tab, as Details and `/event view`
  show it (`Bot.Discord.Infrastructure.EventViewReply`), in a private
  follow-up (flag 64), which does not replace the list. Discord keeps
  the option picked shown in the dropdown, and sends no interaction for
  it picked again, until the list's message is edited, so the pick is
  acknowledged with an update of the list (type 7) that draws it again
  as the pick handed it back, its embeds and components as received
  (`Bot.Discord.Infrastructure.EventListMessage.as_received/1`), without
  asking the server: the dropdown shows no pick, and the same event can
  be picked again. The acknowledgement is the only edit of the list a
  pick makes, sent before the answer is read, so it cannot undo a newer
  redraw of the list by Older, Newer or Refresh. An acknowledgement
  Discord refuses, or whose data cannot be built, is handled as any
  acknowledgement is (`Bot.Discord.Infrastructure.InteractionHandling`):
  the pick goes no further.

  The list was a snapshot, and Discord hands back whatever the pick
  carries: a value that is no event ID, which the bot never posts and so
  does not send to the server, an event of another Discord server, or
  one the server finds the Person may no longer see is answered that the
  event is no longer available
  (`Bot.Discord.Domain.OverviewTab.no_longer_available/0`), ending
  refused as `:not_found`, as Details answers an event gone. The server
  failing or refusing, the Person unresolved or a crash get Details'
  answers (`Bot.Discord.Domain.OverviewTab.not_shown/1`). Every answer is
  a private follow-up.

  A follow-up Discord refuses, or whose call crashes, is logged and ends
  the pick with its answer failed or unknown. No log line carries the
  value picked.
  """

  @behaviour Bot.Discord.Infrastructure.SelectHandler

  alias Bot.Discord.Application.ReadPersonalEventView
  alias Bot.Discord.Domain.EventId
  alias Bot.Discord.Domain.OverviewTab
  alias Bot.Discord.Infrastructure.ActingMember
  alias Bot.Discord.Infrastructure.EventListMessage
  alias Bot.Discord.Infrastructure.EventViewReply

  # Discord's interaction response that updates the message a component
  # sits on.
  @update_message 7

  @impl Bot.Discord.Infrastructure.SelectHandler
  def acknowledgement(interaction, _button_id),
    do:
      {:answer_later,
       %{type: @update_message, data: EventListMessage.as_received(interaction.message)}}

  @impl Bot.Discord.Infrastructure.SelectHandler
  def handle(interaction, _button_id, resolution) do
    %{server_id: server_id} = ActingMember.ids(interaction)

    subject = "dropdown interaction #{interaction.id}"

    EventViewReply.follow_up(
      interaction,
      subject,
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
