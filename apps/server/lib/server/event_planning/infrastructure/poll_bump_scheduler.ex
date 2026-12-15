defmodule Server.EventPlanning.Infrastructure.PollBumpScheduler do
  @moduledoc """
  The scheduler's poll bump job: it bumps the open date polls a bump is
  due for, through `Server.EventPlanning.Application.BumpDatePolls`, which
  records `DatePollBumpDue` for each, in the transaction that stores the
  bump instant it is for. The bot posts the bump.

  A bump is due at whole days before the poll's deadline, by the poll's
  bump setting (`Server.EventPlanning.Domain.DatePoll.bump/2`). A run reads
  the polls due at the current instant, the earliest deadline first, at
  most `:batch_size` at a time along the partial index of the open polls by
  deadline, and bumps each in a transaction of its own, so one that fails
  does not stop the others. The state lives in the poll's row, the last
  bump instant it was bumped for: a bump a run could not record, or that
  came due while the server was down, is recorded at the first run after,
  up to an hour after its instant, and skipped past it.

  Two servers side by side, as Coolify's rolling deploy runs the old and
  the new one together, may both read a poll: the repository stores a
  bump only while the stored poll was not bumped for that instant, under
  its event row's lock, so the second waits for the first one's lock,
  finds the poll bumped and records nothing.

  A run emits `[:server, :event_planning, :poll_bump, :bumped]` with the
  `count` it bumped, 0 included, which `ServerWeb.Telemetry` sums, and logs
  at info how many it bumped when it bumped any, a run that stopped early
  included. Its failures are logged as the other jobs' are (see
  `SchedulerRuns`), naming the event of the poll.

  The process runs once `:first_run` after it starts (10 seconds in
  `config/config.exs`), then every `:interval` (a minute), so a bump is
  recorded within a minute of its instant. The tests turn the process off
  (`enabled: false` in `config/test.exs`) and call `bump/1` themselves.
  """

  alias Server.EventPlanning.Application.BumpDatePolls
  alias Server.EventPlanning.Infrastructure.EctoDatePollRepository
  alias Server.EventPlanning.Infrastructure.SchedulerRuns

  # How a run is logged, and its telemetry event, emitted once per run,
  # which ServerWeb.Telemetry sums (see SchedulerRuns).
  @job %{
    run: "bumping date polls",
    event: &__MODULE__.bumping_poll/1,
    changed: &__MODULE__.bumped_polls/2,
    telemetry_event: [:server, :event_planning, :poll_bump, :bumped]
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

  @doc "Starts the process that bumps the polls due at every interval (see the moduledoc)."
  @spec start_link([option()]) :: GenServer.on_start()
  def start_link(options) do
    batch_size = Keyword.fetch!(options, :batch_size)
    SchedulerRuns.start_link(&bump(now: &1, batch_size: batch_size), options)
  end

  @doc """
  Bumps the open date polls a bump is due for, once.

  Options: `:batch_size`, `:now`, the current instant, in UTC, and
  `:polls`, the implementation of
  `Server.EventPlanning.Domain.DatePollRepository` it reads and bumps
  through, `EctoDatePollRepository` unless given.
  """
  @spec bump(keyword()) :: BumpDatePolls.outcome()
  def bump(options) do
    now = Keyword.fetch!(options, :now)

    outcome =
      BumpDatePolls.run(
        Keyword.get(options, :polls, EctoDatePollRepository),
        now,
        Keyword.fetch!(options, :batch_size),
        &SchedulerRuns.database_away?/2
      )

    :ok = SchedulerRuns.report_run(outcome.bumped, outcome, now, @job)
    outcome
  end

  @doc false
  @spec bumping_poll(String.t()) :: String.t()
  def bumping_poll(event_id), do: "bumping the date poll of event #{event_id}"

  @doc false
  @spec bumped_polls(pos_integer(), DateTime.t()) :: String.t()
  def bumped_polls(bumped, now),
    do: "recorded a bump due for #{bumped} date polls, at " <> DateTime.to_iso8601(now)
end
