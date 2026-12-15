defmodule Server.EventPlanning.Application.CloseDatePollsAtDeadline do
  @moduledoc """
  Closes the open date polls whose deadline has passed, for the
  scheduler: no Person acts. Each poll is closed, by
  `Server.EventPlanning.Domain.DatePoll.close_at_deadline/2`, and
  `DatePollClosed` recorded with the reason `deadline`, in the transaction
  in which the repository freezes its tally to the ballots of the
  participants on the roster then. No date is chosen: the event stays
  picking a date and waits for its organizers.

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
  Runs the use case with `polls`, an implementation of
  `Server.EventPlanning.Domain.DatePollRepository`, at `now`, the current
  instant, in UTC, reading at most `batch_size` polls at a time.

  `stops_run?` is given the kind and the reason of each poll whose close
  failed: one it accepts, such as the database being away, stops the run
  there, as its `stopped_by`. By default none stops it.
  """
  @spec run(module(), DateTime.t(), pos_integer(), (:error | :exit | :throw, term() -> boolean())) ::
          outcome()
  def run(
        polls,
        %DateTime{time_zone: "Etc/UTC"} = now,
        batch_size,
        stops_run? \\ &never_stops_run?/2
      ) do
    outcome =
      EventsInBatches.run(
        &polls.due_to_close(now, &1, &2),
        &close(polls, &1, now),
        batch_size,
        stops_run?
      )

    %{closed: outcome.changed, failed: outcome.failed, stopped_by: outcome.stopped_by}
  end

  defp never_stops_run?(_kind, _reason), do: false

  defp close(polls, poll, now) do
    case DatePoll.close_at_deadline(poll, now) do
      {:ok, closed, recorded} -> store(polls, closed, recorded)
      {:error, reason} -> {:refused, reason}
    end
  end

  defp store(polls, closed, recorded) do
    case polls.close(closed, recorded) do
      :ok -> :changed
      {:error, :not_open} -> :skipped
    end
  end
end
