defmodule Bot.Discord.Infrastructure.DatePollBumpDueHandler do
  @moduledoc """
  The handler of `DatePollBumpDue`: a bump of an event's open date poll is
  due, so the bot draws the event's whole post, then posts the bump in it, a
  reply that mentions the participants on the roster with a Discord account
  who have no ballot yet, with the Vote button
  (`Bot.Discord.Application.BumpDatePoll`, run by
  `Bot.Discord.Infrastructure.EventPosts`). Every other domain event is left
  alone.

  **Critical**: the bump is a mention, a one-time effect no later domain
  event repeats. So a failure is logged here as an error, with why, and
  returned: the dispatcher freezes the Event, and the server retries this
  domain event with a growing delay until it succeeds, or until the bump is
  an hour old and is let go. A replay, a retry or
  a second bot of an overlapping deploy is safe: the run reads the event and
  who has voted as they are now, and claims the bump on the server before it
  posts any of it. A claim another run holds is returned as a failure too,
  logged as a warning, since the second bot of every overlapping deploy
  meets it.

  What leaves nothing to post is no failure, and never freezes the Event:
  everyone on the roster has voted, or only web-only Persons have not; the
  poll is closed or replaced; the bump was recorded more than an hour ago,
  having waited in the stream or failed for that long; a run posted the
  bump already: each logged at info. So is a post a moderator deleted,
  logged as a warning. A bump resumed after a stopped run whose lookup was
  cut at its bound may mention some twice, which is warned of. The lines
  name the event, the poll and the post, never a member.
  """

  @behaviour Bot.Discord.Infrastructure.DomainEventHandler

  alias Bot.Discord.Application.StoppedRunMessages
  alias Bot.Discord.Infrastructure.EventPosts
  alias Janus.Client.DatePollBumpDue

  require Logger

  @impl true
  def critical?, do: true

  @doc """
  Handles `domain_event`. `clock`, which a test may give, gives the current
  instant.
  """
  @impl true
  def handle_event(domain_event, clock \\ &DateTime.utc_now/0)

  def handle_event(%DatePollBumpDue{} = bump_due, clock) do
    request = %{
      event_id: bump_due.data.event_id,
      event_version: bump_due.event_version,
      date_poll_id: bump_due.data.date_poll_id,
      occurred_at: bump_due.occurred_at,
      now: clock.()
    }

    case EventPosts.bump_date_poll(request) do
      {:ok, outcome} ->
        log_outcome(request, outcome)

      # Expected of the second bot in every overlapping deploy: the Event
      # must stay frozen until the run holding the claim is done or its
      # lease ends, lest this bot move its checkpoint past a bump a bot
      # being stopped never finishes.
      {:error, {:claim_bump, :held} = failure} = failed ->
        Logger.warning(
          "Posting the bump of the date poll of event #{request.event_id} waits: " <>
            "#{EventPosts.describe(failure)}. The event is frozen on purpose until that " <>
            "run completes the bump or its lease ends."
        )

        failed

      {:error, failure} = failed ->
        Logger.error(
          "Posting the bump of the date poll of event #{request.event_id} failed: " <>
            "#{EventPosts.describe(failure)}. The event is frozen until it succeeds; " <>
            "meanwhile the organizer's Refresh on the setup card draws its post."
        )

        failed
    end
  end

  def handle_event(_domain_event, _clock), do: :ok

  defp log_outcome(_request, {:mentioned, _count}), do: :ok

  defp log_outcome(request, {:mentioned_past_cut, count}) do
    Logger.warning(
      "The bump of the date poll of event #{request.event_id} (Event version " <>
        "#{request.event_version}) may mention some of #{count} twice: the first " <>
        "#{StoppedRunMessages.most_read()} messages posted in its post since the bump was " <>
        "first claimed do not say whom a stopped run mentioned, so everyone not found " <>
        "mentioned was, rather than the bump be lost."
    )
  end

  defp log_outcome(request, {:post_gone, post_id}) do
    Logger.warning(
      "#{no_bump(request)}: its forum post #{post_id} is gone from Discord (a moderator " <>
        "deleted it or its status card), and no other post can be recorded for the event."
    )
  end

  defp log_outcome(request, nothing_to_post),
    do: Logger.info("#{no_bump(request)}: #{why_none(nothing_to_post)}.")

  defp no_bump(request),
    do:
      "No bump is posted for the date poll #{request.date_poll_id} of event " <>
        request.event_id

  defp why_none(:everyone_voted), do: "everyone on the roster has voted"
  defp why_none(:nobody_to_mention), do: "nobody who has not voted has a Discord account"
  defp why_none(:bumped_already), do: "a run posted it already"
  defp why_none(:too_late), do: "it was recorded more than an hour ago"
  defp why_none(:poll_closed), do: "the poll is closed"
  defp why_none(:poll_replaced), do: "another date poll replaced it"
  defp why_none(:event_gone), do: "the server no longer shows the event"

  defp why_none({:not_picking_a_date, status}),
    do: "the event is " <> String.replace(status, "_", " ")
end
