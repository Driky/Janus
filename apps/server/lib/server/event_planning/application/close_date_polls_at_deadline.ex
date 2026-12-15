defmodule Server.EventPlanning.Application.CloseDatePollsAtDeadline do
  @moduledoc """
  Closes the open date polls whose deadline has passed, for the
  scheduler: no Person acts. Each poll is closed, by
  `Server.EventPlanning.Domain.DatePoll.close_at_deadline/2`, and
  `DatePollClosed` recorded with the reason `deadline`, in the transaction
  in which the repository freezes its tally to the ballots of the
  participants on the roster then.

  When its organizer chose auto-accept, its clear leader is chosen in the
  same transaction, by `Server.EventPlanning.Domain.Event.auto_accept/4`:
  the event is scheduled with that date option, and `DateChosen` and
  `EventScheduled` are recorded after the `DatePollClosed`, naming no
  Person. Otherwise, and when there is no clear leader or its start has
  passed, no date is chosen: the event stays picking a date and waits for
  its organizers. A start passes before the poll closes only when the
  server was down past it, the deadline being before every date option.

  What is chosen, or that nothing is, follows the tally the close freezes:
  a ballot or a change of the roster that commits between the read and the
  close makes the repository refuse it, and the poll is decided again from
  what is stored, as often as that happens, each round following a change
  another request committed.

  Until this runs, a poll past its deadline is still open and takes
  votes: the close, not the deadline, is what ends the vote, so a vote is
  either counted or refused, never taken and left out.

  A run reads the polls due through the repository a batch at a time, the
  deadline that passed first first, and closes each in a transaction of
  its own, by `EventsInBatches`, an event having one open poll at most:
  one whose close fails, or that is stored as the domain no longer takes
  it, does not stop the others and stays open, for the next run; the
  database away, or a read that fails, stops the run, whose outcome still
  reports what it closed before. Nothing but the stored poll decides, so a
  deadline that passed while the server was down is closed by the first
  run after it is back.

  The repository stores a close only while the stored poll is still open
  and its event still picks a date, under the event row's lock: a poll
  another run closed first (two servers side by side during a rolling
  deploy), one an organizer closed or picked from, or one whose event was
  scheduled or cancelled since the read, is skipped, recording nothing,
  and counts neither as closed nor as failed.
  """

  alias Server.EventPlanning.Application.EventsInBatches
  alias Server.EventPlanning.Domain.DatePoll
  alias Server.EventPlanning.Domain.Event

  @typedoc """
  What failed in a run (see `t:EventsInBatches.failure/1`), naming the
  event the poll was opened on; the domain refuses to close a poll closed
  already or whose deadline has not passed.
  """
  @type failure :: EventsInBatches.failure(:not_open | :deadline_not_passed)

  @typedoc """
  What a run did: how many polls it closed, the ones it could not, and
  the failure that stopped it before it read every poll due, nil when
  none did.
  """
  @type outcome :: %{
          closed: non_neg_integer(),
          failed: [failure()],
          stopped_by: failure() | nil
        }

  @doc """
  Runs the use case with `events`, an implementation of
  `Server.EventPlanning.Domain.EventRepository`, `polls`, one of
  `Server.EventPlanning.Domain.DatePollRepository`, and `participations`,
  one of `Server.EventPlanning.Domain.ParticipationRepository`, at `now`,
  the current instant, in UTC, reading at most `batch_size` polls at a
  time.

  `stops_run?` is given the kind and the reason of each poll whose close
  failed: one it accepts, such as the database being away, stops the run
  there, as its `stopped_by`. By default none stops it.
  """
  @spec run(
          module(),
          module(),
          module(),
          DateTime.t(),
          pos_integer(),
          (:error | :exit | :throw, term() -> boolean())
        ) :: outcome()
  def run(
        events,
        polls,
        participations,
        %DateTime{time_zone: "Etc/UTC"} = now,
        batch_size,
        stops_run? \\ &never_stops_run?/2
      ) do
    stores = %{events: events, polls: polls, participations: participations}

    outcome =
      EventsInBatches.run(
        &polls.due_to_close(now, &1, &2),
        &close(stores, &1, now),
        batch_size,
        stops_run?
      )

    %{closed: outcome.changed, failed: outcome.failed, stopped_by: outcome.stopped_by}
  end

  defp never_stops_run?(_kind, _reason), do: false

  defp close(stores, poll, now) do
    case DatePoll.close_at_deadline(poll, now) do
      {:ok, %DatePoll{auto_accept: false} = closed, closes} -> store_close(stores, closed, closes)
      {:ok, %DatePoll{auto_accept: true} = closed, closes} -> choose(stores, closed, closes, now)
      {:error, reason} -> {:refused, reason}
    end
  end

  # Whether a date is chosen depends on the ballots counted, so either way
  # the close is stored only while it freezes the ones this was decided
  # from.
  defp choose(stores, closed, closes, now) do
    {:ok, event} = stores.events.fetch(closed.event_id)
    roster = Enum.map(stores.participations.roster(closed.event_id), & &1.person_id)
    counted = Enum.filter(closed.ballots, &DatePoll.counted?(closed, &1, roster))

    stored =
      case Event.auto_accept(event, closed, roster, now) do
        {:ok, _event, _closed, []} ->
          stores.polls.close_counting(closed, counted, closes)

        {:ok, scheduled, chosen, recorded} ->
          stores.events.auto_accept(scheduled, chosen, counted, closes ++ recorded)

        {:error, :not_picking_a_date} ->
          :moved_on
      end

    case stored do
      :ok -> :changed
      {:ok, _scheduled} -> :changed
      {:error, :changed_since_read} -> close_again(stores, closed, now)
      :moved_on -> :skipped
    end
  end

  # Something committed since the read: a ballot or a change of the roster,
  # and the poll is decided again from what is stored, or something else
  # closed the poll, whose event may have another one open by now. Each
  # round follows a change another request committed, so this ends, with no
  # cap, as for a pick.
  defp close_again(stores, %DatePoll{id: poll_id, event_id: event_id}, now) do
    case stores.polls.open_on(event_id) do
      %DatePoll{id: ^poll_id} = poll -> close(stores, poll, now)
      _closed_or_replaced -> :skipped
    end
  end

  defp store_close(stores, closed, closes) do
    case stores.polls.close(closed, closes) do
      :ok -> :changed
      {:error, :not_open} -> :skipped
    end
  end
end
