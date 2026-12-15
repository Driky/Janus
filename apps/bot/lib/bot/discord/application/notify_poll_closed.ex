defmodule Bot.Discord.Application.NotifyPollClosed do
  @moduledoc """
  Tells the organizers of an event by direct message that its date poll
  closed at its deadline with no date chosen.
  """

  alias Bot.Discord.Application.DrawEventPost
  alias Bot.Discord.Application.Retry
  alias Bot.Discord.Application.StoppedRunMessages
  alias Bot.Discord.Domain.DatePoll
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.PollClosedNotice

  # The name the server records the notice of a domain event under, as one
  # of the bot's one-time effects.
  @effect "poll_closed_notice"

  def run(ports, request) do
    with {:ok, _drawn} <- draw(ports, request.event_id) do
      Retry.once(ports, notify_if_waiting(ports, request), fn ->
        notify_if_waiting(ports, request)
      end)
    end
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

      {:error, reason} ->
        {:error, {:read_event, reason}}
    end
  end

  defp notify(ports, event, request) do
    case ports.server.claim_one_time_effect(
           effect_of(request),
           ports.claimant,
           ports.claim_lease
         ) do
      # No run claimed it before: none can have sent any of it.
      {:ok, :first} ->
        tell_each(ports, event, request, fn _channel_id -> {:ok, []} end)

      # A run claimed it and never completed it: it may have told some.
      {:ok, {:resumed, first_claimed_at}} ->
        tell_each(ports, event, request, fn channel_id ->
          StoppedRunMessages.since(
            first_claimed_at,
            &ports.direct_messages.read_messages_after(channel_id, &1)
          )
        end)

      # Another run may be sending it right now.
      {:ok, :held} ->
        {:error, {:claim_notice, :held}}

      {:ok, :completed} ->
        {:ok, :told_already}

      {:error, reason} ->
        {:error, {:claim_notice, reason}}
    end
  end

  # The notice of the domain event, as the server records it.
  defp effect_of(request),
    do: %{effect: @effect, event_id: request.event_id, event_version: request.event_version}

  # `posted_in` gives what a stopped run may have sent in a direct message
  # channel.
  defp tell_each(ports, event, request, posted_in) do
    {reachable, unreachable} = Enum.split_with(event.organizers, & &1.discord_user_id)
    notice = PollClosedNotice.notice(event, request.envelope_id)

    told =
      Enum.map(
        reachable,
        &{&1.person_id, tell(ports, &1, notice, request.envelope_id, posted_in)}
      )

    # An organizer the notice could not be sent to, for a failure a retry
    # may get past, keeps it claimed and not completed: the others are told,
    # and the run that resumes it tells them.
    case for {_person_id, {:failed, failure}} <- told, do: failure do
      [] ->
        case ports.server.complete_one_time_effect(effect_of(request)) do
          :ok -> {:ok, {:told, told, Enum.map(unreachable, & &1.person_id)}}
          {:error, reason} -> {:error, {:complete_notice, reason}}
        end

      [failure | _more] ->
        {:error, failure}
    end
  end

  defp tell(ports, organizer, notice, envelope_id, posted_in) do
    %{direct_messages: direct_messages} = ports

    with {:open_channel, {:ok, channel_id}} <-
           {:open_channel, direct_messages.open_channel(organizer.discord_user_id)},
         {:read_messages, {:ok, posted}} <- {:read_messages, posted_in.(channel_id)},
         false <- PollClosedNotice.sent?(posted, envelope_id),
         {:send_notice, :ok} <- {:send_notice, direct_messages.send_notice(channel_id, notice)} do
      :sent
    else
      true -> :sent_already
      {_step, {:error, {:refused, _reason} = refused}} -> refused
      {step, {:error, reason}} -> {:failed, {step, reason}}
    end
  end
end
