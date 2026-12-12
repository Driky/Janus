defmodule Server.DomainEvents.FailureLogThrottle do
  @moduledoc """
  What the retry job of the frozen Events remembers of the failures it
  logged, so that a failure repeating at every run is not logged in full
  each time. A pure value, kept in memory by the job between its runs.
  """

  @enforce_keys [:entries]
  defstruct @enforce_keys

  @opaque t :: %__MODULE__{entries: %{term() => term()}}

  @doc "A throttle that remembers no failure: the next one is logged in full."
  @spec new() :: t()
  def new, do: %__MODULE__{entries: %{}}

  @doc """
  Records that `error` failed what `key` names, and says how to log it:
  `:full` for a failure not logged yet, `:quiet` for the same failure
  again.
  """
  @spec failed(t(), term(), Exception.t()) :: {:full | :quiet, t()}
  def failed(%__MODULE__{entries: entries} = throttle, key, error) do
    identity = identity(error)

    case entries do
      %{^key => ^identity} -> {:quiet, throttle}
      _new_failure -> {:full, %{throttle | entries: Map.put(entries, key, identity)}}
    end
  end

  defp identity(error), do: {error.__struct__, Exception.message(error)}
end
