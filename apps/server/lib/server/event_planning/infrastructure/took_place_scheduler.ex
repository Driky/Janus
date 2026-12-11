defmodule Server.EventPlanning.Infrastructure.TookPlaceScheduler do
  @moduledoc """
  The scheduler's job that marks the scheduled events whose end has
  passed as took place.
  """

  require Logger

  alias Server.DomainEvents.Feed
  alias Server.EventPlanning.Application.MarkEventsTookPlace
  alias Server.EventPlanning.Infrastructure.EctoEventRepository

  # Emitted once per run; ServerWeb.Telemetry sums it.
  @marked_event [:server, :event_planning, :took_place, :marked]

  @doc """
  Marks the scheduled events whose end has passed as took place, once.

  Options: `:batch_size` and `:now`, the current instant.
  """
  @spec mark(keyword()) :: MarkEventsTookPlace.outcome()
  def mark(options) do
    now = Keyword.fetch!(options, :now)
    batch_size = Keyword.fetch!(options, :batch_size)
    outcome = MarkEventsTookPlace.run(EctoEventRepository, now, batch_size)
    if outcome.marked > 0, do: report_marked(outcome.marked, now)
    Enum.each(outcome.failed, &report_failed/1)
    :telemetry.execute(@marked_event, %{count: outcome.marked}, %{})
    outcome
  end

  # The database away for a moment is routine; any other failure is
  # logged as an error. Either way the event stays scheduled, and the next
  # run reads it again.
  defp report_failed(%{event_id: event_id, kind: :error, reason: reason} = failure)
       when is_exception(reason) do
    if Feed.retryable?(reason) do
      Logger.warning(
        "marking event #{event_id} as took place could not run, the database is away; " <>
          "the next run tries it again: " <> Exception.message(reason)
      )
    else
      report_error(failure)
    end
  end

  defp report_failed(failure), do: report_error(failure)

  defp report_error(%{event_id: event_id} = failure) do
    Logger.error(
      "marking event #{event_id} as took place failed; the next run tries it again: " <>
        Exception.format(failure.kind, failure.reason, failure.stacktrace)
    )
  end

  defp report_marked(marked, now) do
    Logger.info(
      "marked #{marked} scheduled events as took place, their end having passed at " <>
        DateTime.to_iso8601(now)
    )
  end
end
