defmodule Server.DomainEvents.FailureLogThrottle do
  @moduledoc """
  What the retry job of the frozen Events
  (`Server.DomainEvents.FrozenEventRetries`) remembers of the failures of
  the retries and alerts it logged, so that one failing the same way at
  every run, 5 seconds apart, is not logged with its stack trace each
  time: about 120 of those would surround the Janus admin's alert at 10
  minutes and could bury it. A pure value, which the job keeps in its own
  state between its runs and hands to
  `Server.DomainEvents.FrozenEvents.retry_due/3`; nothing of it is
  written to the database, since the failure is often a write to that
  very frozen record.

  A failure is that of a frozen record's retry, or of its alert, each
  throttled apart (`t:key/0`), so an alert's failure is never hidden
  behind its retry's, nor the other way round. Each keeps an entry per
  error it logged, so one alternating between two errors (a lock wait
  timing out between runs where a constraint refuses the write) is
  throttled too. A failure with an error that has no entry is logged in
  full (`:full`). An error that has one is logged as one short line at
  its first failure at or after the interval past that error's last
  line, full or short, or at once at a `now` before that last line (the
  wall clock stepped back), so the line is never held back beyond the
  interval (`{:repeated, logged_in_full_at, failures_since}`); and not
  at all in between (`:quiet`). The count runs from that error's full
  log, the current failure included, and a short line does not restart
  it.

  **The same error** is the exception's module and message, except for a
  `Postgrex.Error` the server raised: its message ends with the server's
  detail, which for a check or not-null violation is the failing row,
  `updated_at` among its values, the run's `now`, so it changes at every
  run. Its identity is its message without the detail: severity, codes,
  the server's primary message, the query and the metadata (table,
  column, constraint, hint). The stack trace is never part of it.

  **Bounded:** at each failure of a retry or alert, its other errors
  whose last failure, logged or not, is an interval old or more are
  forgotten, so it holds at most the distinct errors that failed within
  one interval, and one of those coming back is logged in full again.
  The one exception is a wall clock stepped back: an error whose last
  failure is after `now` is kept until the clock reaches that last
  failure plus the interval.
  Two errors alternating at every run keep failing within the interval,
  so neither is forgotten. Each run starts from the failures
  of the run before (`start_run/1`) and keeps only those that fail again
  (`end_run/1`), all their errors together. A
  retry or alert that went through, a frozen record no longer due or no
  longer frozen, and one another server node dealt with are dropped by
  construction, so a later failure of it is logged in full again. A
  failed retry or alert rolled back, so it is due again at the next run,
  where its entry is read.
  """

  @enforce_keys [:earlier, :entries]
  defstruct @enforce_keys

  @typedoc "What failed: the retry, or the alert, of a frozen record, by its ID."
  @type key :: {pos_integer(), :retry | :alert}

  @typedoc """
  How a failure is logged: in full, as one short line saying when it was
  logged in full and how many times it failed since, or not at all.
  """
  @type verdict :: :full | {:repeated, DateTime.t(), pos_integer()} | :quiet

  # What tells one failure from another (see the moduledoc).
  @typep identity :: {module(), String.t()}

  # A failure logged in full for a key, by its identity: when it was
  # logged in full, when its last line (full or short) was, when it last
  # failed (logged or not), and how many times it failed after its full
  # log.
  @typep entry :: %{
           logged_in_full_at: DateTime.t(),
           last_logged_at: DateTime.t(),
           last_failed_at: DateTime.t(),
           failures_since: non_neg_integer()
         }

  # earlier: the failures of the run before, read during a run; entries:
  # those of the current run, the only ones kept once it ends.
  @opaque t :: %__MODULE__{
            earlier: %{key() => %{identity() => entry()}},
            entries: %{key() => %{identity() => entry()}}
          }

  @doc "A throttle that remembers no failure: the next one is logged in full."
  @spec new() :: t()
  def new, do: %__MODULE__{earlier: %{}, entries: %{}}

  @doc """
  Starts a run of the retry job: the failures of the run before are read
  by `failed/5`, and only the ones that fail again in this run are kept.
  """
  @spec start_run(t()) :: t()
  def start_run(%__MODULE__{entries: entries}), do: %__MODULE__{earlier: entries, entries: %{}}

  @doc """
  Ends a run of the retry job: the throttle keeps only the failures of
  this run, for the next.
  """
  @spec end_run(t()) :: t()
  def end_run(%__MODULE__{} = throttle), do: %{throttle | earlier: %{}}

  @doc """
  The retries and alerts the throttle holds a failure of, in order: once
  a run ended, those that failed in it.

  The retry job does not use it: it exists to inspect which frozen
  records' retries or alerts are failing, as the tests do.
  """
  @spec failing(t()) :: [key()]
  def failing(%__MODULE__{entries: entries}), do: entries |> Map.keys() |> Enum.sort()

  @doc """
  Records that `error` failed what `key` names at `now`, in the current
  run, and says how to log it (`t:verdict/0`): `:full` for an error
  `key` holds no entry of; `{:repeated, logged_in_full_at,
  failures_since}` for an error it holds, again at or after `interval`
  (in ms) past that error's last line, or before that last line;
  `:quiet` for an error it holds, again within the interval. It forgets
  the other errors of `key` whose last failure is `interval` old or
  more.

  A key fails at most once per run: each due query of the run selects a
  frozen record once, and its retry and its alert are keys of their own.
  A second call for the same key in one run would read only the run
  before, as the first did, and replace what the first stored for the
  key. The first failure would count for nothing: an error new to the
  key would be logged in full again by the second call when it is the
  same error, or lose its entry when the second is another, so that its
  next failure is logged in full again.
  """
  @spec failed(t(), key(), Exception.t(), DateTime.t(), pos_integer()) :: {verdict(), t()}
  def failed(
        %__MODULE__{earlier: earlier, entries: entries} = throttle,
        key,
        error,
        %DateTime{} = now,
        interval
      ) do
    identity = identity(error)

    logged =
      earlier
      |> Map.get(key, %{})
      |> Map.reject(fn {logged_identity, entry} ->
        logged_identity != identity and forgotten?(entry, now, interval)
      end)

    {verdict, entry} =
      case logged do
        %{^identity => entry} ->
          repeated(entry, now, interval)

        _new_failure ->
          {:full,
           %{logged_in_full_at: now, last_logged_at: now, last_failed_at: now, failures_since: 0}}
      end

    {verdict, %{throttle | entries: Map.put(entries, key, Map.put(logged, identity, entry))}}
  end

  # Another error than the one failing now is forgotten once its last
  # failure is an interval old or more, so a key holds at most the errors
  # that failed within one interval. One that failed since, though quiet,
  # is kept: two errors alternating at every run are never forgotten. A
  # now before its last failure (the wall clock stepped back) keeps it,
  # beyond that bound, until the clock reaches that last failure plus the
  # interval.
  defp forgotten?(entry, now, interval), do: interval_past?(entry.last_failed_at, now, interval)

  # At or after the interval past since, the bound inclusive.
  defp interval_past?(since, now, interval),
    do: DateTime.compare(now, DateTime.add(since, interval, :millisecond)) != :lt

  # A short line is due at the interval past the last line, the bound
  # inclusive, or at a now before the last line: the wall clock stepped
  # back, and waiting for the interval would hold the line back for the
  # step on top of it.
  defp repeated(entry, now, interval) do
    entry = %{entry | last_failed_at: now, failures_since: entry.failures_since + 1}

    if DateTime.before?(now, entry.last_logged_at) or
         interval_past?(entry.last_logged_at, now, interval) do
      {{:repeated, entry.logged_in_full_at, entry.failures_since}, %{entry | last_logged_at: now}}
    else
      {:quiet, entry}
    end
  end

  # A Postgres error's message ends with the server's detail, which for a
  # check or not-null violation is the failing row, its updated_at the
  # run's now: everything else in its message tells one failure from
  # another.
  defp identity(%Postgrex.Error{postgres: %{} = postgres} = error),
    do: {Postgrex.Error, Exception.message(%{error | postgres: Map.delete(postgres, :detail)})}

  defp identity(error), do: {error.__struct__, Exception.message(error)}
end
