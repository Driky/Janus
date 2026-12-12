defmodule Bot.Discord.Infrastructure.EventScheduledHandler do
  @moduledoc """
  The handler of `EventScheduled`: an organizer set the date of an event
  gauging interest (or picking a date), fixing it for good, so the bot
  draws its whole post, whose tag becomes Scheduled and whose status card
  shows the date fixed, with Going, then asks everyone Interested now who
  has a Discord account to confirm, in a reply in the post, the confirm
  request (`Bot.Discord.Application.AskToConfirm`, run by
  `Bot.Discord.Infrastructure.EventPosts`). Every other domain event is
  left alone.

  **Critical**, by both rules: the confirm request is a mention of
  everyone Interested, a one-time effect that later handlers depend on
  (those asked follow the post and answer from it), and the drawing gives
  the post its Scheduled tag, which no later domain event redraws (a
  `RosterChanged` only edits the status card). So a failure is logged here
  as an error, with why, and returned: the dispatcher freezes the Event,
  and the server retries this domain event with a growing delay until it
  succeeds. A replay, a retry or a second bot of an overlapping deploy is
  safe: the run re-checks the event as it is now, and claims the request
  on the server before it posts, which records it per domain event (its
  Event and Event version). A run that claims it first posts it whole; a
  run that resumes the claim of one stopped part way looks in the post
  for its own request of this Event version and asks only those it did
  not ask yet; a run that finds it completed asks nobody; and a run that
  finds it held by another run, such as the other bot's, posts nothing
  and fails, so the Event freezes until the server's retry, after that
  run's lease, finds it completed or resumes it.

  What leaves nobody to ask is no failure, and never freezes the Event:
  nobody Interested with a Discord account, everyone asked already, an
  event no longer scheduled, a date moved since, logged at info; a post a
  moderator deleted, which nobody can be asked in, logged as a warning.
  A resumed request whose lookup was cut at its bound asks everyone it
  did not find asked, and warns that some may be mentioned twice, rather
  than lose the request. A read of the event after the request is posted
  that fails keeps the success, and `Bot.Discord.Infrastructure.EventPosts`
  warns. The lines name the event, the post and the Event version, never
  a member.
  """

  @behaviour Bot.Discord.Infrastructure.DomainEventHandler

  alias Bot.Discord.Infrastructure.EventPosts
  alias Janus.Client.EventScheduled

  require Logger

  @impl true
  def critical?, do: true

  @impl true
  def handle_event(%EventScheduled{data: %{event_id: event_id, schedule: schedule}} = scheduled) do
    request = %{
      why: :date_set,
      event_id: event_id,
      event_version: scheduled.event_version,
      schedule: %{
        starts_at: schedule.starts_at,
        time_zone: schedule.time_zone,
        duration_minutes: schedule.duration_minutes
      }
    }

    case EventPosts.ask_to_confirm(request) do
      {:ok, outcome} ->
        log_outcome(request, outcome)

      # Expected of the second bot in every overlapping deploy: the
      # failure freezes the Event, which must stay frozen until the run
      # holding the claim is done or its lease ends, lest this bot move
      # its checkpoint past a request a bot being stopped never finishes.
      {:error, {:claim_request, :held} = failure} = failed ->
        Logger.warning(
          "Asking those Interested in event #{event_id} to confirm its date waits: " <>
            "#{EventPosts.describe(failure)}. The event is frozen on purpose until that " <>
            "run completes the request or its lease ends."
        )

        failed

      {:error, failure} = failed ->
        Logger.error(
          "Asking those Interested in event #{event_id} to confirm its date failed: " <>
            "#{EventPosts.describe(failure)}. The event is frozen until it succeeds; " <>
            "meanwhile the organizer's Refresh on the setup card draws its post."
        )

        failed
    end
  end

  def handle_event(_domain_event), do: :ok

  # A resumed request whose lookup was cut: the run asked everyone it did
  # not find asked, and only the log can say that some may be mentioned
  # twice.
  defp log_outcome(request, {:asked_past_cut, count}) do
    Logger.warning(
      "Asked #{count} Interested in event #{request.event_id} to confirm its date (Event " <>
        "version #{request.event_version}) without telling whom a stopped run of its request " <>
        "asked already: the first 500 messages posted in its post since the date was set hold " <>
        "no end of them, so some may be mentioned twice, rather than the request be lost."
    )
  end

  # Nobody can be asked in a post a moderator deleted, now or on a retry,
  # so the Event is not frozen over it.
  defp log_outcome(request, {:post_gone, post_id}) do
    Logger.warning(
      "Asked nobody in event #{request.event_id} to confirm its date: its forum post " <>
        "#{post_id} is gone from Discord (a moderator deleted it or its status card), and no " <>
        "other post can be recorded for the event."
    )
  end

  defp log_outcome(_request, {:asked, _count}), do: :ok

  # Nothing to ask is no failure: the Event is not frozen over it.
  defp log_outcome(request, nothing_to_ask) do
    Logger.info(
      "Asked nobody in event #{request.event_id} to confirm its date: " <>
        "#{why_nobody(nothing_to_ask)}."
    )
  end

  defp why_nobody(:nobody_to_ask), do: "nobody Interested has a Discord account"
  defp why_nobody(:asked_already), do: "its request asked everyone Interested already"
  defp why_nobody(:date_moved), do: "the event's date moved since, and its change asks for itself"

  defp why_nobody({:not_scheduled, status}),
    do: "the event is " <> String.replace(status, "_", " ")
end
