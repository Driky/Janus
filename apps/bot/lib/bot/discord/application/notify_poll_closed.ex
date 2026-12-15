defmodule Bot.Discord.Application.NotifyPollClosed do
  @moduledoc """
  Tells the organizers of an event by direct message that its date poll
  closed at its deadline with no date chosen.
  """

  alias Bot.Discord.Application.DrawEventPost
  alias Bot.Discord.Domain.DatePoll
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.PollClosedNotice

  # The name the server records the notice of a domain event under, as one
  # of the bot's one-time effects.
  @effect "poll_closed_notice"

  def run(ports, request) do
    with {:ok, _drawn} <- draw(ports, request.event_id),
         do: notify_if_waiting(ports, request)
  end

  # Draws the whole post, handing how the drawing ended to the ports'
  # `drawn`, for the caller to log what only the log can say.
  defp draw(%{drawn: drawn} = ports, event_id) do
    with {:ok, outcome} = drawn_post <- DrawEventPost.run(Map.delete(ports, :drawn), event_id) do
      drawn.(outcome)
      drawn_post
    end
  end

  defp notify_if_waiting(ports, %{date_poll_id: date_poll_id} = request) do
    case ports.server.get_event(request.event_id, nil) do
      {:ok,
       %Event{status: "picking_a_date", date_poll: %DatePoll{date_poll_id: ^date_poll_id}} = event} ->
        notify(ports, event, request)

      {:ok, %Event{status: "picking_a_date"}} ->
        {:ok, :poll_replaced}

      {:ok, %Event{status: status}} ->
        {:ok, {:not_picking_a_date, status}}
    end
  end

  defp notify(ports, event, request) do
    {reachable, unreachable} = Enum.split_with(event.organizers, & &1.discord_user_id)
    notice = PollClosedNotice.notice(event, request.envelope_id)

    {:ok, :first} =
      ports.server.claim_one_time_effect(effect_of(request), ports.claimant, ports.claim_lease)

    told = Enum.map(reachable, &{&1.person_id, tell(ports, &1, notice)})
    :ok = ports.server.complete_one_time_effect(effect_of(request))
    {:ok, {:told, told, Enum.map(unreachable, & &1.person_id)}}
  end

  # The notice of the domain event, as the server records it.
  defp effect_of(request),
    do: %{effect: @effect, event_id: request.event_id, event_version: request.event_version}

  defp tell(ports, organizer, notice) do
    with {:ok, channel_id} <- ports.direct_messages.open_channel(organizer.discord_user_id),
         :ok <- ports.direct_messages.send_notice(channel_id, notice) do
      :sent
    else
      {:error, {:refused, _reason} = refused} -> refused
    end
  end
end
