defmodule Server.EventPlanning.Infrastructure.PollDeadlineScheduler do
  @moduledoc """
  The scheduler's poll deadline job: it closes the open date polls whose
  deadline has passed, through
  `Server.EventPlanning.Application.CloseDatePollsAtDeadline`, which
  records `DatePollClosed`, reason `deadline`, for each, in the
  transaction that closes it, with the `DateChosen` and the
  `EventScheduled` of the clear leader of a poll with auto-accept on. With
  no date chosen, the event stays picking a date, waiting for its
  organizers.

  A run reads the polls due at the current instant, the deadline that
  passed first first, at most `:batch_size` at a time along the partial
  index of the open polls by deadline, and closes each in a transaction of
  its own, so one that fails does not stop the others. The state lives in
  the poll's row: a poll a run could not close, or whose deadline passed
  while the server was down, is closed at the first run after.

  Two servers side by side, as Coolify's rolling deploy runs the old and
  the new one together, may both read a poll: the repository stores a
  close only while the stored poll is still open, under its event row's
  lock, so the second waits for the first one's lock, finds the poll
  closed and records nothing.

  A run emits `[:server, :event_planning, :poll_deadline, :closed]` with
  the `count` it closed, 0 included, which `ServerWeb.Telemetry` sums, and
  logs at info how many it closed when it closed any, a run that stopped
  early included. Its failures are logged as the other jobs' are (see
  `SchedulerRuns`), naming the event of the poll.

  The process runs once `:first_run` after it starts (10 seconds in
  `config/config.exs`), then every `:interval` (a minute), so a poll is
  closed, and votes refused, within a minute of its deadline. The tests
  turn the process off (`enabled: false` in `config/test.exs`) and call
  `close/1` themselves.
  """

  alias Server.EventPlanning.Application.CloseDatePollsAtDeadline
  alias Server.EventPlanning.Infrastructure.EctoDatePollRepository
  alias Server.EventPlanning.Infrastructure.EctoEventRepository
  alias Server.EventPlanning.Infrastructure.EctoParticipationRepository
  alias Server.EventPlanning.Infrastructure.SchedulerRuns

  # How a run is logged, and its telemetry event, emitted once per run,
  # which ServerWeb.Telemetry sums (see SchedulerRuns).
  @job %{
    run: "closing date polls at their deadline",
    event: &__MODULE__.closing_poll/1,
    changed: &__MODULE__.closed_polls/2,
    telemetry_event: [:server, :event_planning, :poll_deadline, :closed]
  }

  @typedoc """
  - `:interval`: the time between two runs, in ms.
  - `:first_run`: the time from the start to the first run, in ms.
  - `:batch_size`: the most polls one read takes.
  """
  @type option ::
          {:interval, pos_integer()}
          | {:first_run, non_neg_integer()}
          | {:batch_size, pos_integer()}

  @spec child_spec([option()]) :: Supervisor.child_spec()
  def child_spec(options), do: %{id: __MODULE__, start: {__MODULE__, :start_link, [options]}}

  @doc "Starts the process that closes the polls due at every interval (see the moduledoc)."
  @spec start_link([option()]) :: GenServer.on_start()
  def start_link(options) do
    batch_size = Keyword.fetch!(options, :batch_size)
    SchedulerRuns.start_link(&close(now: &1, batch_size: batch_size), options)
  end

  @doc """
  Closes the open date polls whose deadline has passed, once.

  Options: `:batch_size`, `:now`, the current instant, in UTC, and
  `:polls`, the implementation of
  `Server.EventPlanning.Domain.DatePollRepository` it reads and closes
  through, `EctoDatePollRepository` unless given.
  """
  @spec close(keyword()) :: CloseDatePollsAtDeadline.outcome()
  def close(options) do
    now = Keyword.fetch!(options, :now)

    outcome =
      CloseDatePollsAtDeadline.run(
        EctoEventRepository,
        Keyword.get(options, :polls, EctoDatePollRepository),
        EctoParticipationRepository,
        now,
        Keyword.fetch!(options, :batch_size),
        &SchedulerRuns.database_away?/2
      )

    :ok = SchedulerRuns.report_run(outcome.closed, outcome, now, @job)
    outcome
  end

  @doc false
  @spec closing_poll(String.t()) :: String.t()
  def closing_poll(event_id), do: "closing the date poll of event #{event_id} at its deadline"

  @doc false
  @spec closed_polls(pos_integer(), DateTime.t()) :: String.t()
  def closed_polls(closed, now) do
    "closed #{closed} date polls at their deadline, it having passed at " <>
      DateTime.to_iso8601(now)
  end
end
