defmodule Server.EventPlanning.Application.MarkEventsTookPlace do
  @moduledoc """
  Marks the scheduled events whose end, their start plus their duration,
  has passed as took place, for the scheduler: no Person acts. Each event
  becomes Took place and records `EventTookPlace` in the same
  transaction, by `Server.EventPlanning.Domain.Event.mark_took_place/2`,
  so the follow-ups it unlocks, such as remaining expenses, can start.
  Only scheduled events are marked: an event gauging interest, a tentative
  date included, picking a date, a draft, a cancelled event and one past
  Took place never are.

  A run reads the candidates through the repository a batch at a time,
  oldest end first, and marks each event in a transaction of its own, by
  `EventsInBatches`: one whose marking fails, or that is stored as the
  domain no longer takes it, does not stop the others and stays
  scheduled, for the next run; the database away, or a read that fails,
  stops the run, whose outcome still reports what it marked before.

  The repository stores a mark only while the stored event is still
  scheduled, with the date the run read, in one conditional statement: an
  event another run marked first (two servers side by side during a
  rolling deploy), a cancel took first, or whose date changed since the
  read, is skipped, recording nothing, and counts neither as marked nor
  as failed.
  """

  alias Server.EventPlanning.Application.EventsInBatches
  alias Server.EventPlanning.Domain.Event

  @typedoc """
  What failed in a run (see `EventsInBatches.failure/0`); the domain
  refuses to mark an event that is not scheduled or has not ended.
  """
  @type failure ::
          %{
            event_id: String.t() | nil,
            kind: :error | :exit | :throw,
            reason: term(),
            stacktrace: Exception.stacktrace()
          }
          | %{event_id: String.t(), kind: :refused, reason: :not_scheduled | :not_ended}

  @typedoc """
  What a run did: how many events it marked, the ones it could not, and
  the failure that stopped it before it read every event that ended, nil
  when none did.
  """
  @type outcome :: %{
          marked: non_neg_integer(),
          failed: [failure()],
          stopped_by: failure() | nil
        }

  @doc """
  Runs the use case with `events`, an implementation of
  `Server.EventPlanning.Domain.EventRepository`, at `now`, the current
  instant, in UTC, since the ends are compared in UTC, reading at most
  `batch_size` events at a time.

  `stops_run?` is given the kind and the reason of each event whose
  marking failed: one it accepts, such as the database being away, which
  every event after it would meet too, stops the run there, as its
  `stopped_by`, rather than being reported in `failed` and gone past. By
  default none stops it.
  """
  @spec run(module(), DateTime.t(), pos_integer(), (:error | :exit | :throw, term() -> boolean())) ::
          outcome()
  def run(
        events,
        %DateTime{time_zone: "Etc/UTC"} = now,
        batch_size,
        stops_run? \\ &never_stops_run?/2
      ) do
    outcome =
      EventsInBatches.run(
        &events.ended_scheduled(now, &1, &2),
        &mark(events, &1, now),
        batch_size,
        stops_run?
      )

    %{marked: outcome.changed, failed: outcome.failed, stopped_by: outcome.stopped_by}
  end

  defp never_stops_run?(_kind, _reason), do: false

  defp mark(events, event, now) do
    case Event.mark_took_place(event, now) do
      {:ok, took_place, recorded} -> store_mark(events, took_place, recorded)
      {:error, reason} -> {:refused, reason}
    end
  end

  defp store_mark(events, took_place, recorded) do
    case events.mark_took_place(took_place, recorded) do
      :ok -> :changed
      {:error, :not_scheduled} -> :skipped
    end
  end
end
