defmodule Server.EventPlanning.Infrastructure.SchedulerRuns do
  @moduledoc """
  What the scheduler's jobs of Event Planning share: the process that
  runs a job on a timer, and how a run is reported once its use case
  returns. Each job gives its own wording and telemetry event (`t:job/0`),
  so a log line says which job it comes from: the marking of the events
  that ended as took place (`TookPlaceScheduler`), the archiving of the
  events whose archiving delay has passed (`ArchivingScheduler`), the
  closing of the date polls whose deadline has passed
  (`PollDeadlineScheduler`) and the bumping of those a bump is due for
  (`PollBumpScheduler`), which both count polls and name each by its
  event, having one open poll at most.

  The process (`start_link/2`) runs the job once `:first_run` after it
  starts, then every `:interval`, at the current instant. Since a run
  stops on every failure and reports it, the process lives on and runs
  again at the next interval: crashing would only restart it and its
  first run, to fail the same way. It is no child of a supervisor on its
  own: each job is, with a `child_spec/1` that starts it through
  `start_link/2`, so `child_spec/1` here raises rather than name a
  `start_link/1` there is none of.

  A run (`report_run/4`) logs at info what it changed when it changed any
  event, a run that stopped early included, then its failures, and emits
  the job's telemetry event with the `count` it changed, 0 included.

  An event the run could not change for a reason of its own is logged as
  an error, naming it; it stays as it is, and the next run reads it
  again. That covers an event whose change failed, one stored as the
  domain no longer takes it, which the read answers with its ID and goes
  past, and one the domain refused, logged with the refusal's reason. The
  database away (`database_away?/2`) stops the run at the event that met
  it, with one warning naming the event. A read that fails, whether it
  raises, throws or exits, stops the run too: a warning when the database
  is away, an error with the failure otherwise, such as a missing table
  or grant.
  """

  use GenServer

  require Logger

  alias Server.DomainEvents.Feed

  @typedoc """
  How a job reports a run: `run`, the whole run in its log lines (such as
  "marking events as took place"), `event`, the work on the event with the
  given ID (such as "marking event <ID> as took place"), `changed`, the
  info line of a run that changed the given count of events at the given
  instant, and `telemetry_event`, the event emitted once per run with the
  `count` it changed.
  """
  @type job :: %{
          run: String.t(),
          event: (String.t() -> String.t()),
          changed: (pos_integer(), DateTime.t() -> String.t()),
          telemetry_event: [atom(), ...]
        }

  @typedoc """
  - `:interval`: the time between two runs, in ms.
  - `:first_run`: the time from the start to the first run, in ms.
  """
  @type timing :: {:interval, pos_integer()} | {:first_run, non_neg_integer()}

  @doc """
  Starts the process that calls `run` with the current instant, in UTC,
  once `:first_run` after it starts, then every `:interval`. Other options
  are ignored, so a job passes its own options on whole.
  """
  @spec start_link((DateTime.t() -> term()), [timing() | {atom(), term()}]) ::
          GenServer.on_start()
  def start_link(run, options) when is_function(run, 1) do
    first_run = Keyword.fetch!(options, :first_run)
    interval = Keyword.fetch!(options, :interval)
    GenServer.start_link(__MODULE__, {run, first_run, interval})
  end

  @doc """
  Raises: a job, such as `TookPlaceScheduler`, is the child of a
  supervisor, and starts this process through `start_link/2`.
  """
  @spec child_spec(term()) :: no_return()
  def child_spec(_options) do
    module = inspect(__MODULE__)

    raise ArgumentError,
          "#{module} is no child of a supervisor on its own: start a job, such " <>
            "as Server.EventPlanning.Infrastructure.TookPlaceScheduler, which starts it " <>
            "through start_link/2"
  end

  @impl GenServer
  def init({run, first_run, interval}) do
    _timer = Process.send_after(self(), :run, first_run)
    {:ok, %{run: run, interval: interval}}
  end

  @impl GenServer
  def handle_info(:run, state) do
    _outcome = state.run.(DateTime.utc_now())
    _timer = Process.send_after(self(), :run, state.interval)
    {:noreply, state}
  end

  @typedoc "The failures of a run, as its use case reports them."
  @type failures :: %{
          required(:failed) => [map()],
          required(:stopped_by) => map() | nil,
          optional(atom()) => term()
        }

  @doc """
  Whether a failure is the database away for a moment (Postgres
  restarting, the pool out of connections), which is routine and stops
  the run: every event after the one that met it would meet it too. Any
  other failure (a missing table or grant, a bug) would fail the same way
  again, so it is logged as an error, where it stays visible. Either way
  the next run tries again. DBConnection exits from a checkout, rather
  than raising, when the pool it checks out from is gone or goes down
  meanwhile, as when the repository's pool restarts.
  """
  @spec database_away?(:error | :exit | :throw, term()) :: boolean()
  def database_away?(:error, reason), do: is_exception(reason) and Feed.retryable?(reason)
  def database_away?(:exit, {_reason, {DBConnection.Holder, :checkout, _args}}), do: true
  def database_away?(_kind, _reason), do: false

  @doc """
  Reports a run of `job` at `now` that changed `changed` events: logs at
  info how many when it changed any, then the events it could not change,
  then what stopped it, if anything did, and emits the job's telemetry
  event with the count.
  """
  @spec report_run(non_neg_integer(), failures(), DateTime.t(), job()) :: :ok
  def report_run(changed, outcome, now, job) do
    if changed > 0, do: Logger.info(job.changed.(changed, now))
    Enum.each(outcome.failed, &report_failed(&1, job))
    if outcome.stopped_by, do: report_stopped(outcome.stopped_by, job)
    :telemetry.execute(job.telemetry_event, %{count: changed}, %{})
    :ok
  end

  defp cause(:error, exception), do: Exception.message(exception)
  defp cause(:exit, reason), do: Exception.format_exit(reason)

  defp report_stopped(%{event_id: nil, kind: kind, reason: reason} = failure, job) do
    if database_away?(kind, reason) do
      Logger.warning(
        "#{job.run} could not run, the database is away; the next run tries again: " <>
          cause(kind, reason)
      )
    else
      Logger.error(
        "#{job.run} failed; the next run tries again: " <>
          Exception.format(kind, reason, failure.stacktrace)
      )
    end
  end

  # Only the database away stops a run at an event.
  defp report_stopped(%{event_id: event_id, kind: kind, reason: reason}, job) do
    Logger.warning(
      "#{job.event.(event_id)} could not run, the database is away; the run stops " <>
        "there, and the next one tries again: " <> cause(kind, reason)
    )
  end

  # An event that failed otherwise stays as it is, and the next run reads
  # it again. One the domain refused raised nothing, so its reason alone
  # says why.
  defp report_failed(%{event_id: event_id, kind: :refused, reason: reason}, job) do
    Logger.error(
      "#{job.event.(event_id)} failed; the next run tries it again: " <>
        "the domain refused it, #{reason}"
    )
  end

  defp report_failed(%{event_id: event_id} = failure, job) do
    Logger.error(
      "#{job.event.(event_id)} failed; the next run tries it again: " <>
        Exception.format(failure.kind, failure.reason, failure.stacktrace)
    )
  end
end
