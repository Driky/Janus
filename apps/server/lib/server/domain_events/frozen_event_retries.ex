defmodule Server.DomainEvents.FrozenEventRetries do
  @moduledoc """
  The retry job of the frozen Events: a process of the server's
  supervision tree that runs `Server.DomainEvents.FrozenEvents.retry_due/3`
  every `:interval` (5 seconds in `config/config.exs`), asking for the
  replay of the head of each frozen Event whose next retry is due, or
  whose replay was sent and got no outcome for too long. A retry a
  consumer asks for now (`FrozenEvents.retry_now/3`) only makes the next
  retry due, so this job asks for that replay too, at its next run, as a
  retry asked for, which it does not count: it is the one path that asks
  for the replays of the retries.

  The same run alerts the Janus admin, once per frozen Event, of each
  Event whose freeze has been a critical failure for `:alert_after` (10
  minutes), whatever its retries did: with a run every 5 seconds, the
  alert lands within 10 minutes and 5 seconds of the critical failure.
  It is the one path that alerts.

  The consumers never schedule a retry: the server drives the retries and
  the resumes, one replay in flight per frozen Event at a time, which its
  streams claim once per consumer, so two overlapping bots of a deploy
  never both retry or resume one. Each frozen Event is retried in a
  transaction of its own, with its frozen record locked, and a head is
  asked for only while it is still open, so several server nodes running
  this job never ask twice for one, nor alert twice of one.

  One frozen Event whose retry or alert fails is logged as an error by
  `retry_due/3`, which goes on with the others, so it never holds back
  their retries or alerts; so is one whose frozen record another
  transaction holds locked for more than 3 seconds, rather than waiting
  for the Repo's query timeout, which would read as the database away.
  Such a failure rolled back, so it is due again at the next run, and
  one that repeats would log a stack trace every 5 seconds, burying the
  Janus admin's alert. So the process keeps, in its state, what it
  logged (`Server.DomainEvents.FailureLogThrottle`), hands it to each
  run and keeps the one the run returns: the same failure repeating is
  logged in full once, then as one short line at most once per
  `:repeated_failure_log_interval` of `Server.DomainEvents.FrozenEvents`
  (10 minutes). Nothing of it is written to the database, since the
  failure is often a write to that very frozen record. A restart of the
  process, by its supervisor or with the server, starts it empty, so the
  next failure is logged in full once more. Several server nodes each
  keep their own: each logs the first failure in full, and at most one
  short line per interval per frozen record, for its retry and for its
  alert.

  A run that fails because the database is away
  (`Server.DomainEvents.Feed.retryable?/1`) logs a warning; any other
  failure of the whole run, such as a missing table or grant, logs an
  error with the exception. Either way the process keeps the throttle it
  had before that run, lives on and runs again at the next interval, as
  `Server.DomainEvents.Retention` does. What that run's retries and
  alerts logged before it failed is lost, so after one such run a
  failure it logged is logged once more at the next run, should it fail
  there, in full or as its short line. While every run fails as a whole
  (one frozen record's retry ending each run as the database away, say),
  the retries and alerts before the failure are logged at each run as if
  nothing had been logged since the last run that went through: a
  failure the kept throttle holds no entry of in full at each run, and
  one it holds as its short line at each run once the interval passed,
  its count stuck. Such runs never reach the alerts anyway.

  The tests turn the process off (`enabled: false` in `config/test.exs`)
  and call `retry_due/2` or `retry_due/3` themselves, or start it and
  send it `:run`.
  """

  use GenServer

  require Logger

  alias Server.DomainEvents.{FailureLogThrottle, Feed, FrozenEvents}

  @typedoc "- `:interval`: the time between two runs, in ms."
  @type option :: {:interval, pos_integer()}

  @spec start_link([option()]) :: GenServer.on_start()
  def start_link(options), do: GenServer.start_link(__MODULE__, options)

  @impl GenServer
  def init(options) do
    interval = Keyword.fetch!(options, :interval)
    _timer = Process.send_after(self(), :run, interval)
    {:ok, %{interval: interval, throttle: FailureLogThrottle.new()}}
  end

  @impl GenServer
  def handle_info(:run, %{interval: interval} = state) do
    throttle = run(state)
    _timer = Process.send_after(self(), :run, interval)
    {:noreply, %{state | throttle: throttle}}
  end

  # A run that fails as a whole keeps the throttle the job had: what its
  # own retries and alerts logged is lost, so the next run logs those
  # failures again, in full or as their short line, and while every run
  # fails as a whole they are logged so at each run. The run's now is the
  # throttle's clock.
  defp run(%{interval: interval, throttle: throttle}) do
    {_requested, throttle} = FrozenEvents.retry_due(DateTime.utc_now(), throttle, [])
    throttle
  rescue
    error ->
      :ok = report_failure(error, __STACKTRACE__, interval)
      throttle
  end

  # The database away for a moment is routine. Any other failure would fail
  # the same way again: a crash would only restart the process, so it is
  # logged as an error and tried again at the next interval.
  defp report_failure(error, stacktrace, interval) do
    if Feed.retryable?(error) do
      Logger.warning(
        "the retry job of the frozen Events could not run, the database is away; it tries " <>
          "again in #{interval} ms: " <> Exception.message(error)
      )
    else
      Logger.error(
        "the retry job of the frozen Events failed; it tries again in #{interval} ms: " <>
          Exception.format(:error, error, stacktrace)
      )
    end
  end
end
