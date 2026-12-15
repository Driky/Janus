defmodule Server.EventPlanning.Application.BumpDatePolls do
  @moduledoc """
  Bumps the open date polls a bump is due for, for the scheduler: no
  Person acts. Each poll is bumped, by
  `Server.EventPlanning.Domain.DatePoll.bump/2`, which says when a bump is
  due, and `DatePollBumpDue` recorded, in one transaction. The poll stays
  as it is otherwise: the bot decides from the domain event whom to remind,
  by who has voted then.

  A run reads the polls due through the repository a batch at a time, the
  earliest deadline first, and bumps each in a transaction of its own, by
  `EventsInBatches`, an event having one open poll at most: one whose bump
  fails, or that is stored as the domain no longer takes it, does not stop
  the others, and is due at the next run while its hour of grace lasts;
  the database away, or a read that fails, stops the run, whose outcome
  still reports what it bumped before.

  The stored poll says which bump instant it was last bumped for, and the
  repository stores a bump only while the poll is open, not bumped for
  that instant yet, and its event still picks a date, under the event
  row's lock: a poll another run bumped first (two servers side by side
  during a rolling deploy), or one closed or whose event moved on since the
  read, is skipped, recording nothing, and counts neither as bumped nor as
  failed.
  """

  alias Server.EventPlanning.Application.EventsInBatches
  alias Server.EventPlanning.Domain.DatePoll

  @typedoc """
  What failed in a run (see `t:EventsInBatches.failure/1`), naming the
  event of the poll. The domain refuses to bump a poll (`kind`
  `:refused`) when the repository read one it should not have: one closed
  already or that no bump is due for.
  """
  @type failure :: EventsInBatches.failure(:not_open | :no_bump_due)

  @typedoc """
  What a run did: how many polls it bumped, the ones it could not, and
  the failure that stopped it before it read every poll due, nil when
  none did.
  """
  @type outcome :: %{
          bumped: non_neg_integer(),
          failed: [failure()],
          stopped_by: failure() | nil
        }

  @doc """
  Runs the use case with `polls`, an implementation of
  `Server.EventPlanning.Domain.DatePollRepository`, at `now`, the current
  instant, in UTC, reading at most `batch_size` polls at a time.

  `stops_run?` is given the kind and the reason of each poll whose bump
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
        &polls.due_to_bump(now, &1, &2),
        &bump(polls, &1, now),
        batch_size,
        stops_run?
      )

    %{bumped: outcome.changed, failed: outcome.failed, stopped_by: outcome.stopped_by}
  end

  defp never_stops_run?(_kind, _reason), do: false

  defp bump(polls, poll, now) do
    case DatePoll.bump(poll, now) do
      {:ok, bumped, recorded} -> store(polls, bumped, recorded)
      {:error, reason} -> {:refused, reason}
    end
  end

  defp store(polls, bumped, recorded) do
    case polls.bump(bumped, recorded) do
      :ok -> :changed
      {:error, :not_due} -> :skipped
    end
  end
end
