defmodule Server.DomainEvents.FailureLogThrottle do
  @moduledoc """
  What the retry job of the frozen Events remembers of the failures it
  logged, so that a failure repeating at every run is not logged in full
  each time. A pure value, kept in memory by the job between its runs.
  """

  @enforce_keys [:earlier, :entries]
  defstruct @enforce_keys

  @opaque t :: %__MODULE__{earlier: %{term() => term()}, entries: %{term() => term()}}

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
  What the throttle holds a failure of, in order: the retries and alerts
  that failed in the run it ends.
  """
  @spec failing(t()) :: [term()]
  def failing(%__MODULE__{entries: entries}), do: entries |> Map.keys() |> Enum.sort()

  @doc """
  Records that `error` failed what `key` names at `now`, and says how to
  log it: `:full` for a failure not logged yet; `{:repeated,
  logged_in_full_at, failures_since}` for the same failure again once
  `interval` (in ms) passed since its last line, with when it was logged
  in full and how many times it failed since; `:quiet` for the same
  failure again within the interval.
  """
  @spec failed(t(), term(), Exception.t(), DateTime.t(), pos_integer()) ::
          {:full | {:repeated, DateTime.t(), pos_integer()} | :quiet, t()}
  def failed(
        %__MODULE__{earlier: earlier, entries: entries} = throttle,
        key,
        error,
        now,
        interval
      ) do
    identity = identity(error)

    {verdict, entry} =
      case earlier do
        %{^key => %{identity: ^identity} = entry} ->
          repeated(entry, now, interval)

        _new_failure ->
          {:full,
           %{identity: identity, logged_in_full_at: now, last_logged_at: now, failures_since: 0}}
      end

    {verdict, %{throttle | entries: Map.put(entries, key, entry)}}
  end

  defp repeated(entry, now, interval) do
    entry = %{entry | failures_since: entry.failures_since + 1}
    due_at = DateTime.add(entry.last_logged_at, interval, :millisecond)

    if DateTime.compare(now, due_at) == :lt do
      {:quiet, entry}
    else
      {{:repeated, entry.logged_in_full_at, entry.failures_since}, %{entry | last_logged_at: now}}
    end
  end

  # A Postgres error's message ends with the server's detail, which for a
  # check or not-null violation is the failing row, its updated_at the
  # run's now: everything else in the message tells one failure from
  # another.
  defp identity(%Postgrex.Error{postgres: %{} = postgres} = error),
    do: {Postgrex.Error, Exception.message(%{error | postgres: Map.delete(postgres, :detail)})}

  defp identity(error), do: {error.__struct__, Exception.message(error)}
end
