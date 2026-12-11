defmodule Bot.Discord.Infrastructure.OpenListedEventSelect do
  @moduledoc """
  The handler of the dropdown under the event list (`open_listed_event`,
  tied to no event, see `Bot.Discord.Domain.EventList`), whose option
  picked carries the event's ID. A pick opens the picker's personal event
  view of that event on its Overview tab, as Details and `/event view`
  show it (`Bot.Discord.Infrastructure.EventViewReply`), in a private
  follow-up (flag 64): the pick is acknowledged with a deferred update
  (type 6) of the list, which the view does not replace. Discord keeps
  the option picked shown in the dropdown, and sends no interaction for
  it picked again, until the list's message is edited, so once the answer
  is sent the list is drawn again as the pick handed it back, its embeds
  and components as received
  (`Bot.Discord.Infrastructure.EventListMessage.as_received/1`), without
  asking the server: the dropdown shows no pick, and the same event can
  be picked again.

  The list was a snapshot, and Discord hands back whatever the pick
  carries: a value that is no event ID, which the bot never posts and so
  does not send to the server, an event of another Discord server, or
  one the server finds the Person may no longer see is answered that the
  event is no longer available
  (`Bot.Discord.Domain.OverviewTab.no_longer_available/0`), ending
  refused as `:not_found`, as Details answers an event gone. The server
  failing or refusing, the Person unresolved or a crash get Details'
  answers (`Bot.Discord.Domain.OverviewTab.not_shown/1`). Every answer is
  a private follow-up, and the list is drawn again after each.

  A follow-up Discord refuses, or whose call crashes, is logged and ends
  the pick with its answer failed or unknown. A redraw of the list
  Discord refuses, or whose call crashes, leaves only the pick shown: it
  is logged, and the pick ends as its answer did. No log line carries the
  value picked.
  """

  @behaviour Bot.Discord.Infrastructure.SelectHandler

  alias Bot.Discord.Application.ReadPersonalEventView
  alias Bot.Discord.Domain.EventId
  alias Bot.Discord.Domain.OverviewTab
  alias Bot.Discord.Infrastructure.ActingMember
  alias Bot.Discord.Infrastructure.DiscordCall
  alias Bot.Discord.Infrastructure.EventListMessage
  alias Bot.Discord.Infrastructure.EventViewReply

  require Logger

  @impl Bot.Discord.Infrastructure.SelectHandler
  def acknowledgement(_interaction, _button_id), do: {:answer_later, %{type: 6}}

  @impl Bot.Discord.Infrastructure.SelectHandler
  def handle(interaction, _button_id, resolution) do
    %{server_id: server_id} = ActingMember.ids(interaction)

    subject = "dropdown interaction #{interaction.id}"

    answer =
      EventViewReply.follow_up(
        interaction,
        subject,
        resolution,
        &read(picked_event_id(interaction.data.values), server_id, &1),
        {OverviewTab.no_longer_available(), :not_found}
      )

    clear_pick(interaction, subject)
    answer
  end

  # The list drawn again as the pick handed it back, which clears the
  # pick; the answer is sent already, so a failure here leaves only the
  # pick shown, and is logged.
  defp clear_pick(interaction, subject) do
    case DiscordCall.guarded(fn ->
           discord_api().edit_interaction_response(
             interaction,
             EventListMessage.as_received(interaction.message)
           )
         end) do
      {:ok, _message} ->
        :ok

      {:error, why} ->
        Logger.error(
          "Could not draw the event list of the #{subject} again to clear its pick: " <>
            inspect(why)
        )

      {:crashed, crash} ->
        Logger.error(
          "Drawing the event list of the #{subject} again to clear its pick crashed, " <>
            "so whether Discord got it is unknown: " <> crash
        )
    end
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

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end
