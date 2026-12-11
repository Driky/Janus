defmodule Server.EventPlanning.Application.MarkEventsTookPlace do
  @moduledoc """
  Marks the scheduled events whose end has passed as took place.
  """

  alias Server.EventPlanning.Domain.Event

  @typedoc """
  An event the run could not mark: its ID, and what its marking raised,
  threw or exited with, with the stacktrace, for the caller to log.
  """
  @type failure :: %{
          event_id: String.t(),
          kind: :error | :exit | :throw,
          reason: term(),
          stacktrace: Exception.stacktrace()
        }

  @typedoc "What a run did: how many events it marked, and the ones it could not."
  @type outcome :: %{marked: non_neg_integer(), failed: [failure()]}

  @doc """
  Runs the use case with `events`, an implementation of
  `Server.EventPlanning.Domain.EventRepository`, at `now`, the current
  instant, reading at most `batch_size` events at a time.
  """
  @spec run(module(), DateTime.t(), pos_integer()) :: outcome()
  def run(events, %DateTime{} = now, batch_size),
    do: mark_batches(events, now, batch_size, nil, %{marked: 0, failed: []})

  defp mark_batches(events, now, batch_size, after_event, outcome) do
    batch = events.ended_scheduled(now, after_event, batch_size)
    outcome = Enum.reduce(batch, outcome, &tally(mark(events, &1, now), &2))

    if length(batch) < batch_size,
      do: %{outcome | failed: Enum.reverse(outcome.failed)},
      else: mark_batches(events, now, batch_size, List.last(batch), outcome)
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
