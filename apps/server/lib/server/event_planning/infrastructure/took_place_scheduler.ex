defmodule Server.EventPlanning.Infrastructure.TookPlaceScheduler do
  @moduledoc """
  The scheduler's job that marks the scheduled events whose end, their
  start plus their duration, has passed as took place, through
  `Server.EventPlanning.Application.MarkEventsTookPlace`, which records
  `EventTookPlace` for each, in the transaction that stores its status.
  The follow-ups an event that took place unlocks, such as remaining
  expenses, read it from there.

  A run reads the scheduled events whose end has passed at the current
  instant, oldest end first, at most `:batch_size` at a time along the
  partial index of the scheduled events by their end, and marks each in a
  transaction of its own, so one that fails does not stop the others. An
  event whose end passed while the server was down is marked at the first
  run after it is back: nothing but its status and its end decides.

  Two servers side by side, as Coolify's rolling deploy runs the old and
  the new one together, may both read an event: the repository stores a
  mark only while the stored event is still scheduled with the date the
  run read, in one conditional statement, so the second waits for the
  first one's row lock, finds it took place and records nothing. An event
  a cancel took first stays cancelled, with no `EventTookPlace`, and one
  marked first refuses the cancel (`:already_took_place`).

  A run emits `[:server, :event_planning, :took_place, :marked]` with the
  `count` it marked, 0 included, which `ServerWeb.Telemetry` sums, and
  logs at info how many it marked when it marked any. An event it could
  not mark is logged, naming it, as a warning when the database was away
  (`Server.DomainEvents.Feed.retryable?/1`), as an error otherwise; it
  stays scheduled, and the next run reads it again.

  The process runs once `:first_run` after it starts (10 seconds in
  `config/config.exs`), then every `:interval` (a minute). A run that
  fails as a whole, its read included, because the database is away logs
  a warning; any other failure, such as a missing table or grant, logs an
  error with the exception. Either way the process lives on and runs
  again at the next interval: crashing would only restart it and its
  first run, to fail the same way. The tests turn the process off
  (`enabled: false` in `config/test.exs`) and call `mark/1` themselves.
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

  Options: `:batch_size`, `:now`, the current instant, and `:events`, the
  implementation of `Server.EventPlanning.Domain.EventRepository` it
  reads and marks through, `EctoEventRepository` unless given.
  """
  @spec mark(keyword()) :: MarkEventsTookPlace.outcome()
  def mark(options) do
    now = Keyword.fetch!(options, :now)
    batch_size = Keyword.fetch!(options, :batch_size)
    events = Keyword.get(options, :events, EctoEventRepository)
    outcome = MarkEventsTookPlace.run(events, now, batch_size, &database_away?/2)
    if outcome.marked > 0, do: report_marked(outcome.marked, now)
    Enum.each(outcome.failed, &report_failed/1)
    if outcome.stopped_by, do: report_stopped(outcome.stopped_by)
    :telemetry.execute(@marked_event, %{count: outcome.marked}, %{})
    outcome
  end

  # The database away for a moment (Postgres restarting, the pool out of
  # connections) is routine, and stops the run: every event after the one
  # that met it would meet it too. Any other failure (a missing table or
  # grant, a bug) would fail the same way again, so it is logged as an
  # error, where it stays visible. Either way the next run tries again.
  defp database_away?(:error, reason), do: is_exception(reason) and Feed.retryable?(reason)
  defp database_away?(_kind, _reason), do: false

  defp report_stopped(%{event_id: nil, kind: kind, reason: reason} = failure) do
    if database_away?(kind, reason) do
      Logger.warning(
        "marking events as took place could not run, the database is away; the next " <>
          "run tries again: " <> Exception.message(reason)
      )
    else
      Logger.error(
        "marking events as took place failed; the next run tries again: " <>
          Exception.format(kind, reason, failure.stacktrace)
      )
    end
  end

  # Only the database away stops a run at an event.
  defp report_stopped(%{event_id: event_id, reason: reason}) do
    Logger.warning(
      "marking event #{event_id} as took place could not run, the database is away; the " <>
        "run stops there, and the next one tries again: " <> Exception.message(reason)
    )
  end

  # An event that failed otherwise stays scheduled, and the next run reads
  # it again.
  defp report_failed(%{event_id: event_id} = failure) do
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
