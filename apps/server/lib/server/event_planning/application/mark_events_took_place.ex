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
  oldest end first, each batch past the last event the one before read,
  until a batch reads fewer than its size, and marks each event in a
  transaction of its own. One whose marking fails (it raises, throws or
  exits) does not stop the others: it is reported in the outcome, with
  what it failed with, for the caller to log, and stays scheduled, so the
  next run reads it again; the paging past it keeps this run from reading
  it over and over.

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
  with the stacktrace, for the caller to log.
  """
  @type failure :: %{
          event_id: String.t() | nil,
          kind: :error | :exit | :throw,
          reason: term(),
          stacktrace: Exception.stacktrace()
        }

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
  instant, reading at most `batch_size` events at a time.
  """
  @spec run(module(), DateTime.t(), pos_integer()) :: outcome()
  def run(events, %DateTime{} = now, batch_size),
    do: mark_batches(events, now, batch_size, nil, %{marked: 0, failed: [], stopped_by: nil})

  defp mark_batches(events, now, batch_size, cursor, outcome) do
    case read(events, now, cursor, batch_size) do
      {:ok, {batch, cursor}} ->
        outcome = Enum.reduce(batch, outcome, &tally(mark(events, &1, now), &2))

        if length(batch) < batch_size,
          do: finish(outcome),
          else: mark_batches(events, now, batch_size, cursor, outcome)

      {:stopped, failure} ->
        finish(%{outcome | stopped_by: failure})
    end
  end

  defp finish(outcome), do: %{outcome | failed: Enum.reverse(outcome.failed)}

  # A read that fails stops the run, which cannot go on without it; the
  # events marked before stay marked, and the outcome says so.
  defp read(events, now, cursor, batch_size) do
    {:ok, events.ended_scheduled(now, cursor, batch_size)}
  rescue
    error ->
      {:stopped, %{event_id: nil, kind: :error, reason: error, stacktrace: __STACKTRACE__}}
  end

  defp tally(:marked, outcome), do: %{outcome | marked: outcome.marked + 1}
  defp tally(:skipped, outcome), do: outcome
  defp tally({:failed, failure}, outcome), do: %{outcome | failed: [failure | outcome.failed]}

  defp mark(events, event, now) do
    {:ok, took_place, recorded} = Event.mark_took_place(event, now)

    case events.mark_took_place(took_place, recorded) do
      :ok -> :marked
      {:error, :not_scheduled} -> :skipped
    end
  catch
    kind, reason ->
      {:failed,
       %{event_id: event.id.value, kind: kind, reason: reason, stacktrace: __STACKTRACE__}}
  end
end
