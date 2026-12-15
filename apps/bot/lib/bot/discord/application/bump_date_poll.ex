defmodule Bot.Discord.Application.BumpDatePoll do
  @moduledoc """
  Posts the bump of an event's open date poll once its `DatePollBumpDue`
  reaches the bot (`Bot.Discord.Domain.PollBump`): a reply in the event post
  that mentions the participants on the roster with a Discord account who
  have no ballot yet, with the Vote button. A web-only Person is not
  mentioned: email reaches them once it exists.

  A `DatePollBumpDue` recorded more than an hour ago, which waited in the
  stream, the bot down or the Event frozen, posts nothing (`:too_late`),
  before anything is drawn or claimed. The server records a bump at most an
  hour after its instant, and a poll's instants are 24 hours apart, so two
  bumps of a poll are posted at least 22 hours apart, less the seconds a run
  takes. A bump whose runs failed for over an hour is let go the same way,
  and so is the rest of one a stopped run posted in part: nobody further is
  mentioned. Otherwise:

  1. It draws the whole post first (`Bot.Discord.Application.DrawEventPost`),
     as every run that posts in it does, so the post exists and its status
     card shows the poll. A drawing that fails fails the run; a post a
     moderator deleted, which no other post can replace, has nobody to
     mention in it (`{:post_gone, post_id}`).
  2. The domain event may be handled long after the bump was due (a replay,
     the retry of a frozen Event, a bot down or lagging), so it reads the
     event again as it is now, with its current poll: nothing is posted once
     the poll is closed (`:poll_closed`), another one replaced it
     (`:poll_replaced`), the event no longer picks a date
     (`{:not_picking_a_date, status}`) or the server no longer shows it
     (`:event_gone`).
  3. It reads the roster for no Person. A ballot is one whatever the tally
     makes of it, so whoever left the roster and came back has voted.
     Nothing is posted when everyone on the roster has voted
     (`:everyone_voted`), or when nobody who has not has a Discord account
     (`:nobody_to_mention`).
  4. The bump is one one-time effect of the bot's consumer, named by the
     domain event's Event and Event version, posted by
     `Bot.Discord.Application.MentionInPost`, so a replay or a second bot of
     an overlapping deploy never posts a second one: `{:mentioned, count}`,
     how many it mentioned, `{:mentioned_past_cut, count}` when some may be
     mentioned twice, `:bumped_already`, or the failure
     `{:claim_bump, :held}` while another run holds it.

  A step the server or Discord refuses fails the run with the step and why;
  one that may pass runs steps 2 to 4 once more, whole, after `retry_delay`
  (`Bot.Discord.Application.Retry`): its claim, by the same claimant, is
  resumed, so that retry mentions only whom the first attempt did not.
  """

  alias Bot.Discord.Application.DrawEventPost
  alias Bot.Discord.Application.MentionInPost
  alias Bot.Discord.Application.Retry
  alias Bot.Discord.Domain.DatePoll
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.PollBump

  # The bump of a domain event, as one of the bot's one-time effects. Its
  # name is the one the server records it under.
  @effect %{
    name: "poll_bump",
    claim_step: :claim_bump,
    complete_step: :complete_bump,
    done_already: :bumped_already
  }

  @typedoc """
  The `DatePollBumpDue` the bump is for: the event, the Event version it
  produced, the date poll the bump is due for, when the server recorded
  it (`occurred_at`), and the current instant (`now`).
  """
  @type request :: %{
          event_id: String.t(),
          event_version: pos_integer(),
          date_poll_id: String.t(),
          occurred_at: DateTime.t(),
          now: DateTime.t()
        }

  @typedoc "How a run ended with nothing failed (see the steps above)."
  @type outcome ::
          {:mentioned | :mentioned_past_cut, pos_integer()}
          | :bumped_already
          | :too_late
          | :everyone_voted
          | :nobody_to_mention
          | :poll_closed
          | :poll_replaced
          | :event_gone
          | {:not_picking_a_date, status :: String.t()}
          | {:post_gone, post_id :: String.t()}

  @typedoc """
  Why a run failed: the drawing's failure, the step the server or Discord
  refused, and why, or a failure that may pass with no time left to retry.
  """
  @type failure ::
          DrawEventPost.failure()
          | {:read_event
             | :read_roster
             | :claim_bump
             | :complete_bump
             | :read_messages
             | :post_bump
             | :reopen_post, reason :: term()}
          | {:no_time_to_retry, failure()}

  @doc """
  Bumps the date poll of `request`, with `ports`, those of
  `Bot.Discord.Application.MentionInPost`, with a server that also reads the
  event's roster (`Bot.Discord.Application.MentionServer`).
  """
  @spec run(MentionInPost.ports(), request()) :: {:ok, outcome()} | {:error, failure()}
  def run(ports, request) do
    if PollBump.too_late?(request.occurred_at, request.now),
      do: {:ok, :too_late},
      else: draw_and_bump(ports, request)
  end

  defp draw_and_bump(ports, request) do
    case DrawEventPost.run_reporting(ports, request.event_id) do
      # Nothing to post in, now or on a retry.
      {:ok, {:post_gone, _post_id}} = gone ->
        gone

      {:ok, _drawn} ->
        Retry.once(ports, bump_if_open(ports, request), fn -> bump_if_open(ports, request) end)

      {:error, _failure} = failed ->
        failed
    end
  end

  defp bump_if_open(ports, %{date_poll_id: date_poll_id} = request) do
    case ports.server.get_event(request.event_id, nil) do
      {:ok,
       %Event{status: "picking_a_date", date_poll: %DatePoll{date_poll_id: ^date_poll_id}} = event} ->
        if DatePoll.open?(event.date_poll),
          do: bump(ports, event, request),
          else: {:ok, :poll_closed}

      {:ok, %Event{status: "picking_a_date"}} ->
        {:ok, :poll_replaced}

      {:ok, %Event{status: status}} ->
        {:ok, {:not_picking_a_date, status}}

      {:error, :not_found} ->
        {:ok, :event_gone}

      {:error, reason} ->
        {:error, {:read_event, reason}}
    end
  end

  defp bump(ports, event, request) do
    case ports.server.get_event_roster(request.event_id) do
      {:ok, roster} ->
        not_voted = Enum.reject(roster, &(&1.person_id in event.date_poll.voter_ids))
        mention(ports, event, request, not_voted)

      {:error, reason} ->
        {:error, {:read_roster, reason}}
    end
  end

  defp mention(_ports, _event, _request, []), do: {:ok, :everyone_voted}

  defp mention(ports, event, request, not_voted) do
    case for %{discord_user_id: user_id} <- not_voted, user_id != nil, do: user_id do
      [] -> {:ok, :nobody_to_mention}
      user_ids -> MentionInPost.run(ports, reply(event, request, user_ids), request)
    end
  end

  defp reply(event, request, user_ids) do
    %{
      kind: @effect,
      post_step: :post_bump,
      event: event,
      user_ids: user_ids,
      marker: PollBump.marker(request.event_version),
      messages: &PollBump.messages(event.event_id, event.date_poll, request.event_version, &1)
    }
  end
end
