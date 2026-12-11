defmodule Server.EventPlanning.Infrastructure.TookPlaceScheduler do
  @moduledoc """
  The scheduler's job that marks the scheduled events whose end has
  passed as took place.
  """

  use GenServer

  require Logger

  alias Server.DomainEvents.Feed
  alias Server.EventPlanning.Application.MarkEventsTookPlace
  alias Server.EventPlanning.Infrastructure.EctoEventRepository

  # Emitted once per run; ServerWeb.Telemetry sums it.
  @marked_event [:server, :event_planning, :took_place, :marked]

  @typedoc """
  - `:interval`: the time between two runs, in ms.
  - `:first_run`: the time from the start to the first run, in ms.
  - `:batch_size`: the most events one read takes.
  """
  @type option ::
          {:interval, pos_integer()}
          | {:first_run, non_neg_integer()}
          | {:batch_size, pos_integer()}

  @spec start_link([option()]) :: GenServer.on_start()
  def start_link(options), do: GenServer.start_link(__MODULE__, options)

  @impl GenServer
  def init(options) do
    _timer = Process.send_after(self(), :run, Keyword.fetch!(options, :first_run))
    {:ok, Keyword.take(options, [:interval, :batch_size])}
  end

  @impl GenServer
  def handle_info(:run, options) do
    interval = Keyword.fetch!(options, :interval)
    :ok = run(Keyword.fetch!(options, :batch_size), interval)
    _timer = Process.send_after(self(), :run, interval)
    {:noreply, options}
  end

  defp run(batch_size, interval) do
    _outcome = mark(now: DateTime.utc_now(), batch_size: batch_size)
    :ok
  rescue
    error -> report_run_failure(error, __STACKTRACE__, interval)
  end

  # The database away for a moment (Postgres restarting, the pool out of
  # connections) is routine. Any other failure (a missing table or grant,
  # a bug) would fail the same way again: a crash would only restart the
  # process, and its first run, so it is logged as an error and tried
  # again at the next interval, where it stays visible.
  defp report_run_failure(error, stacktrace, interval) do
    if Feed.retryable?(error) do
      Logger.warning(
        "marking events as took place could not run, the database is away; it tries " <>
          "again in #{interval} ms: " <> Exception.message(error)
      )
    else
      Logger.error(
        "marking events as took place failed; it tries again in #{interval} ms: " <>
          Exception.format(:error, error, stacktrace)
      )
    end
  end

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
