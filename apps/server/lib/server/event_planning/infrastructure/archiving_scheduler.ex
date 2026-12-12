defmodule Server.EventPlanning.Infrastructure.ArchivingScheduler do
  @moduledoc """
  The scheduler's job that archives the events that took place whose
  archiving delay (`:archive_after`, 48 hours in `config/config.exs`) has
  passed since they were marked as took place, through
  `Server.EventPlanning.Application.ArchiveDueEvents`, which records
  `EventArchived` for each, in the transaction that stores it Done. The
  delay leaves room to record remaining expenses once the event is over;
  it runs from the marking (`took_place_at`), not from the end, so an
  event marked late still gets all of it. No expense is recorded yet, so
  every event that took place is archived once its delay has passed; the
  stories of expenses add the condition.

  A run reads the events that took place whose delay has passed at the
  current instant, the one marked first first, at most `:batch_size` at
  a time along the partial index of the events that took place by the
  instant they did, and archives each in a transaction of its own, so one
  that fails does not stop the others. The state lives in the event row:
  an event a run could not archive, or that a server stopping or crashing
  left took place, is archived at the first run after, and one whose delay
  passed while the server was down is archived once it is back.

  Two servers side by side, as Coolify's rolling deploy runs the old and
  the new one together, may both read an event: the repository stores an
  archiving only while the stored event still took place, in one
  conditional statement under the row's lock that raises its Event
  version, so the second waits for the first one's lock, finds it done
  and records nothing. An event done already is never read again.

  A run emits `[:server, :event_planning, :archiving, :archived]` with the
  `count` it archived, 0 included, which `ServerWeb.Telemetry` sums, and
  logs at info how many it archived when it archived any, a run that
  stopped early included. Its failures are logged as the took place
  scheduler's are (see `SchedulerRuns`): an event it could not archive is
  an error naming it, and the run goes on; the database away stops the
  run at the event that met it, with one warning; a read that fails stops
  it too, with a warning when the database is away and an error
  otherwise.

  The process runs once `:first_run` after it starts (10 seconds in
  `config/config.exs`), then every `:interval` (a minute), so an event is
  archived within a minute of its delay passing. Since the run itself
  stops on every failure and reports it, the process lives on and runs
  again at the next interval. The tests turn the process off
  (`enabled: false` in `config/test.exs`) and call `archive/1`
  themselves.
  """

  use GenServer

  require Logger

  alias Server.EventPlanning.Application.ArchiveDueEvents
  alias Server.EventPlanning.Infrastructure.EctoEventRepository
  alias Server.EventPlanning.Infrastructure.SchedulerRuns

  # Emitted once per run; ServerWeb.Telemetry sums it.
  @archived_event [:server, :event_planning, :archiving, :archived]

  # How its failures are logged (see SchedulerRuns).
  @wording %{
    run: "archiving events that took place",
    event: &__MODULE__.archiving_event/1
  }

  @typedoc """
  - `:interval`: the time between two runs, in ms.
  - `:first_run`: the time from the start to the first run, in ms.
  - `:batch_size`: the most events one read takes.
  - `:archive_after`: the archiving delay, in ms.
  """
  @type option ::
          {:interval, pos_integer()}
          | {:first_run, non_neg_integer()}
          | {:batch_size, pos_integer()}
          | {:archive_after, non_neg_integer()}

  @spec start_link([option()]) :: GenServer.on_start()
  def start_link(options), do: GenServer.start_link(__MODULE__, options)

  @impl GenServer
  def init(options) do
    _timer = Process.send_after(self(), :run, Keyword.fetch!(options, :first_run))
    {:ok, Keyword.take(options, [:interval, :batch_size, :archive_after])}
  end

  @impl GenServer
  def handle_info(:run, options) do
    _outcome =
      archive(
        now: DateTime.utc_now(),
        batch_size: Keyword.fetch!(options, :batch_size),
        archive_after: Keyword.fetch!(options, :archive_after)
      )

    _timer = Process.send_after(self(), :run, Keyword.fetch!(options, :interval))
    {:noreply, options}
  end

  @doc """
  Archives the events that took place whose archiving delay has passed,
  once.

  Options: `:batch_size`, `:archive_after`, the archiving delay, in
  milliseconds, `:now`, the current instant, in UTC, and `:events`, the
  implementation of `Server.EventPlanning.Domain.EventRepository` it
  reads and archives through, `EctoEventRepository` unless given.
  """
  @spec archive(keyword()) :: ArchiveDueEvents.outcome()
  def archive(options) do
    events = Keyword.get(options, :events, EctoEventRepository)
    now = Keyword.fetch!(options, :now)

    outcome =
      ArchiveDueEvents.run(
        events,
        now,
        Keyword.fetch!(options, :archive_after),
        Keyword.fetch!(options, :batch_size),
        &SchedulerRuns.database_away?/2
      )

    if outcome.archived > 0, do: report_archived(outcome.archived, now)
    :ok = SchedulerRuns.report_failures(outcome, @wording)
    :telemetry.execute(@archived_event, %{count: outcome.archived}, %{})
    outcome
  end

  @doc false
  @spec archiving_event(String.t()) :: String.t()
  def archiving_event(event_id), do: "archiving event #{event_id}"

  defp report_archived(archived, now) do
    Logger.info(
      "archived #{archived} events that took place, their archiving delay having passed at " <>
        DateTime.to_iso8601(now)
    )
  end
end
