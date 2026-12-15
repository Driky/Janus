defmodule Bot.Discord.Infrastructure.DatePollClosedHandler do
  @moduledoc """
  The handler of `DatePollClosed`: an event's date poll closed, once and
  for good, so the bot draws the event's whole post
  (`Bot.Discord.Application.DrawEventPost`, run by
  `Bot.Discord.Infrastructure.EventPosts`): its status card says that the
  poll is closed and that the organizers pick the date, where it said
  until when to vote, with its final tally and no Vote button. The draw reads
  the event as the server gives it now, its current poll with it, so a
  replay, a retry or a second bot of an overlapping deploy draws the same
  post again, and one handled once the event moved on (its date set,
  cancelled) draws what it is then, whatever closed the poll. Every other
  domain event is left alone.

  When the deadline closed the poll, it then tells the organizers that the
  date is theirs to pick: each with a Discord account gets the poll-closed
  notice, a direct message
  (`Bot.Discord.Application.NotifyPollClosed`). With auto-accept on, the
  deadline of a poll with a clear leader scheduled the event as it closed
  the poll, so there is no date to pick, and the confirm request, an
  `EventScheduled`'s, tells everyone. An organizer who closed it, by
  closing it early, picking or setting a date or cancelling the event,
  knows it, and nobody is told.

  **Critical**, by both rules: the notice is a one-time effect, and an
  event whose poll closed with no date chosen waits for its organizers, so
  no later domain event of the Event is sure to come, and a failed draw
  skipped would leave the card asking for votes the server refuses. So a
  failure is logged here as an error, with what fixes it, and returned:
  the dispatcher freezes the Event, and the server retries this domain
  event with a growing delay until it succeeds. Meanwhile the organizer's
  Refresh on the setup card draws the whole post. A post that cannot be
  drawn, such as in a forum whose Picking a date tag was deleted, keeps
  nobody from the notice once it is recorded: the organizers are told, and
  the drawing's failure returned. The notice is claimed on
  the server before any is sent, so a replay, a retry or a second bot
  sends nobody a second one; a claim another run holds is returned as a
  failure too, logged as a warning, since the second bot of every
  overlapping deploy meets it.

  What leaves nothing to draw is no failure: an event the server no longer
  shows, or a post a moderator deleted. Nor is what leaves an organizer
  untold for good: one Discord refuses the direct message for, such as one
  who blocks them, logged as a warning, and one with no Discord account,
  whom only email, not built yet, would reach, logged at info. Nobody is
  told once the event moved on from the poll, or an earlier run told them,
  logged at info. The lines name organizers by PersonId alone.
  """

  @behaviour Bot.Discord.Infrastructure.DomainEventHandler

  alias Bot.Discord.Application.StoppedRunMessages
  alias Bot.Discord.Infrastructure.EventPosts
  alias Janus.Client.DatePollClosed

  require Logger

  @impl true
  def critical?, do: true

  @doc """
  Handles `domain_event`. `clock`, which a test may give, gives the current
  instant.
  """
  @impl true
  def handle_event(domain_event, clock \\ &DateTime.utc_now/0)

  def handle_event(%DatePollClosed{data: %{reason: "deadline"}} = closed, clock) do
    request = %{
      envelope_id: closed.id,
      event_id: closed.data.event_id,
      event_version: closed.event_version,
      date_poll_id: closed.data.date_poll_id,
      now: clock.()
    }

    case EventPosts.notify_poll_closed(request) do
      # No retry sends a notice this run completed: how telling the
      # organizers went is logged now, whatever kept the post from being
      # drawn.
      {:error, {:not_drawn, failure, notice}} ->
        log_not_drawn(request.event_id, failure)
        log_notice(request, notice)
        {:error, failure}

      notice ->
        log_notice(request, notice)
        with {:ok, _outcome} <- notice, do: :ok
    end
  end

  def handle_event(%DatePollClosed{data: %{event_id: event_id}}, _clock) do
    with {:error, failure} = failed <- EventPosts.draw(event_id) do
      log_not_drawn(event_id, failure)
      failed
    end
  end

  def handle_event(_domain_event, _clock), do: :ok

  defp log_not_drawn(event_id, failure) do
    Logger.error(
      "Drawing the forum post of event #{event_id}, whose date poll closed, failed: " <>
        "#{EventPosts.describe(failure)}. Meanwhile the organizer's Refresh on the setup " <>
        "card draws it."
    )
  end

  defp log_notice(request, {:ok, outcome}), do: log_outcome(request, outcome)

  # Expected of the second bot in every overlapping deploy: the Event must
  # stay frozen until the run holding the claim is done or its lease ends,
  # lest this bot move its checkpoint past a notice a bot being stopped
  # never finishes.
  defp log_notice(request, {:error, {:claim_notice, :held} = failure}) do
    Logger.warning(
      "Telling the organizers of event #{request.event_id} that its date poll closed " <>
        "waits: #{EventPosts.describe(failure)}. The event is frozen on purpose until " <>
        "that run completes the notice or its lease ends."
    )
  end

  defp log_notice(request, {:error, failure}) do
    Logger.error(
      "Telling the organizers of event #{request.event_id} that its date poll closed " <>
        "failed: #{EventPosts.describe(failure)}. The event is frozen until it " <>
        "succeeds; meanwhile the organizer's Refresh on the setup card draws its post."
    )
  end

  defp log_outcome(request, {:told, told, without_account}) do
    for {person_id, how} <- told, do: log_told(request.event_id, person_id, how)

    for person_id <- without_account do
      Logger.info(
        "Organizer #{person_id} of event #{request.event_id} is not told that its date poll " <>
          "closed: they have no Discord account, and email is not built yet."
      )
    end

    :ok
  end

  defp log_outcome(request, told_nobody) do
    Logger.info(
      "Nobody is told that the date poll #{request.date_poll_id} of event " <>
        "#{request.event_id} closed: #{why_nobody(told_nobody)}."
    )
  end

  defp log_told(_event_id, _person_id, told) when told in [:sent, :sent_already], do: :ok

  defp log_told(event_id, person_id, {:refused, reason}) do
    Logger.warning(
      "Organizer #{person_id} of event #{event_id} is not told that its date poll closed: " <>
        "Discord refuses the bot's direct message to them (#{inspect(reason)}). They may " <>
        "block direct messages from the Discord server, have left it, or have deleted their " <>
        "account. The status card still says that the organizers pick the date."
    )
  end

  defp log_told(event_id, person_id, :sent_past_cut) do
    Logger.warning(
      "Organizer #{person_id} of event #{event_id} may be told twice that its date poll " <>
        "closed: the first #{StoppedRunMessages.most_read()} messages of their direct " <>
        "message channel since the notice was first claimed do not say whether a stopped run " <>
        "sent it, so it was sent, rather than lost."
    )
  end

  defp why_nobody(:told_already), do: "a run told its organizers already"
  defp why_nobody(:poll_replaced), do: "another date poll replaced it"
  defp why_nobody(:event_gone), do: "the server no longer shows the event"

  defp why_nobody({:not_picking_a_date, status}),
    do: "the event is " <> String.replace(status, "_", " ")
end
