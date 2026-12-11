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
  oldest end first, each batch from the cursor where the one before
  stopped, until a batch reads fewer than its size, and marks each event
  in a transaction of its own. One whose marking fails (it raises, throws
  or exits, or the domain refuses it, which a repository that reads as
  the domain does never makes it), or that is stored as the domain no
  longer takes it, so the repository could not read it, does not stop the
  others: it is reported in the outcome, with what it failed with, or the
  refusal's reason, for the caller to log, and stays scheduled, so the
  next run reads it again; the paging past it keeps this run from reading
  it over and over. A failure the caller's `stops_run?` accepts, such as
  the database being away, stops the run there instead, as does a read
  that fails: the outcome then still reports what the run marked before,
  with the failure that stopped it, so nothing committed goes unreported.

  The repository stores a mark only while the stored event is still
  scheduled, with the date the run read, in one conditional statement: an
  event another run marked first (two servers side by side during a
  rolling deploy), a cancel took first, or whose date changed since the
  read, is skipped, recording nothing, and counts neither as marked nor
  as failed.
  """

  alias Server.EventPlanning.Domain.Event

  @typedoc """
  What failed in a run: the ID of the event whose marking failed, or nil
  for a read of the events, and what it raised, threw or exited with,
  with the stacktrace, for the caller to log (none for an event the
  repository could not read, which only names it with what its mapping
  raised); or the ID of an event the
  domain refused to mark (`kind` `:refused`), with the refusal's reason,
  which no stacktrace goes with.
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
    outcome = %{marked: 0, failed: [], stopped_by: nil}
    mark_batches(events, now, batch_size, stops_run?, nil, outcome)
  end

  defp never_stops_run?(_kind, _reason), do: false

  defp mark_batches(events, now, batch_size, stops_run?, cursor, outcome) do
    case read(events, now, cursor, batch_size) do
      {:ok, {batch, cursor}} ->
        outcome =
          Enum.reduce_while(batch, outcome, &tally(mark(events, &1, now), &2, stops_run?))

        if outcome.stopped_by || length(batch) < batch_size,
          do: finish(outcome),
          else: mark_batches(events, now, batch_size, stops_run?, cursor, outcome)

      {:stopped, failure} ->
        finish(%{outcome | stopped_by: failure})
    end
  end

  defp finish(outcome), do: %{outcome | failed: Enum.reverse(outcome.failed)}

  # A read that fails (it raises, throws or exits) stops the run, which
  # cannot go on without it; the events marked before stay marked, and the
  # outcome says so.
  defp read(events, now, cursor, batch_size) do
    {:ok, events.ended_scheduled(now, cursor, batch_size)}
  catch
    kind, reason ->
      {:stopped, %{event_id: nil, kind: kind, reason: reason, stacktrace: __STACKTRACE__}}
  end

  defp tally(:marked, outcome, _stops_run?), do: {:cont, %{outcome | marked: outcome.marked + 1}}
  defp tally(:skipped, outcome, _stops_run?), do: {:cont, outcome}

  defp tally({:failed, %{kind: :refused} = refusal}, outcome, _stops_run?),
    do: {:cont, %{outcome | failed: [refusal | outcome.failed]}}

  defp tally({:failed, failure}, outcome, stops_run?) do
    if stops_run?.(failure.kind, failure.reason),
      do: {:halt, %{outcome | stopped_by: failure}},
      else: {:cont, %{outcome | failed: [failure | outcome.failed]}}
  end

  # An event stored as the domain no longer takes it is reported as
  # failed, with what its mapping raised, which no stacktrace of this run
  # goes with.
  defp mark(_events, {:error, event_id, exception}, _now),
    do: {:failed, %{event_id: event_id, kind: :error, reason: exception, stacktrace: []}}

  # The repository's read and the domain agree on which events ended, so
  # the domain refuses an event only when a repository reads otherwise:
  # that event is reported as failed, with the refusal's reason.
  defp mark(events, {:ok, event}, now) do
    case Event.mark_took_place(event, now) do
      {:ok, took_place, recorded} -> store_mark(events, took_place, recorded)
      {:error, reason} -> {:failed, %{event_id: event.id.value, kind: :refused, reason: reason}}
    end
  catch
    kind, reason ->
      {:failed,
       %{event_id: event.id.value, kind: kind, reason: reason, stacktrace: __STACKTRACE__}}
  end

  defp store_mark(events, took_place, recorded) do
    case events.mark_took_place(took_place, recorded) do
      :ok -> :marked
      {:error, :not_scheduled} -> :skipped
    end
  end
end
