defmodule Server.EventPlanning.Infrastructure.TookPlaceScheduler do
  @moduledoc """
  The scheduler's job that marks the scheduled events whose end, their
  start plus their duration, has passed as took place, through
  `Server.EventPlanning.Application.MarkEventsTookPlace`, which records
  `EventTookPlace` for each, in the transaction that stores its status.
  The marking keeps the run's instant as the instant the event took
  place, which its archiving delay runs from: `ArchivingScheduler`
  archives it once that delay has passed.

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
  logs at info how many it marked when it marked any, a run that stopped
  early included. An event it could not mark for a reason of its own is
  logged as an error, naming it, and the run goes on; it stays
  scheduled, and the next run reads it again. That covers an event whose
  marking failed, one stored as the domain no longer takes it, which the
  read answers with its ID and goes past, and one the domain refused to
  mark, logged with the refusal's reason. The database away
  (`Server.DomainEvents.Feed.retryable?/1`, or an exit from
  DBConnection's checkout, when the pool is gone) stops the run at the
  event that met it, since every event after it would meet it too, with
  one warning naming the event. A read that fails, whether it raises,
  throws or exits, stops the run too: a warning when the database is
  away, an error with the failure otherwise, such as a missing table or
  grant.

  The process runs once `:first_run` after it starts (10 seconds in
  `config/config.exs`), then every `:interval` (a minute). Since the run
  itself stops on every failure and reports it, the process lives on and
  runs again at the next interval: crashing would only restart it and its
  first run, to fail the same way. The tests turn the process off
  (`enabled: false` in `config/test.exs`) and call `mark/1` themselves.
  """

  use GenServer

  require Logger

  alias Server.EventPlanning.Application.MarkEventsTookPlace
  alias Server.EventPlanning.Infrastructure.EctoEventRepository
  alias Server.EventPlanning.Infrastructure.SchedulerRuns

  # Emitted once per run; ServerWeb.Telemetry sums it.
  @marked_event [:server, :event_planning, :took_place, :marked]

  # How its failures are logged (see SchedulerRuns).
  @wording %{
    run: "marking events as took place",
    event: &__MODULE__.marking_event/1
  }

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
    _outcome = mark(now: DateTime.utc_now(), batch_size: Keyword.fetch!(options, :batch_size))
    _timer = Process.send_after(self(), :run, Keyword.fetch!(options, :interval))
    {:noreply, options}
  end

  @doc """
  Marks the scheduled events whose end has passed as took place, once.

  Options: `:batch_size`, `:now`, the current instant, in UTC, since the
  ends are compared in UTC, and `:events`, the implementation of
  `Server.EventPlanning.Domain.EventRepository` it reads and marks
  through, `EctoEventRepository` unless given.
  """
  @spec mark(keyword()) :: MarkEventsTookPlace.outcome()
  def mark(options) do
    events = Keyword.get(options, :events, EctoEventRepository)
    mark(events, Keyword.fetch!(options, :now), Keyword.fetch!(options, :batch_size))
  end

  defp mark(events, %DateTime{time_zone: "Etc/UTC"} = now, batch_size) do
    outcome = MarkEventsTookPlace.run(events, now, batch_size, &SchedulerRuns.database_away?/2)
    if outcome.marked > 0, do: report_marked(outcome.marked, now)
    :ok = SchedulerRuns.report_failures(outcome, @wording)
    :telemetry.execute(@marked_event, %{count: outcome.marked}, %{})
    outcome
  end

  @doc false
  @spec marking_event(String.t()) :: String.t()
  def marking_event(event_id), do: "marking event #{event_id} as took place"

  defp report_marked(marked, now) do
    Logger.info(
      "marked #{marked} scheduled events as took place, their end having passed at " <>
        DateTime.to_iso8601(now)
    )
  end
end
