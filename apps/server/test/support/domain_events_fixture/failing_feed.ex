defmodule Server.DomainEventsFixture.FailingFeed do
  @moduledoc """
  The read side of the outbox as `Server.DomainEvents.Feed` gives it,
  except that once the calling process gave `fail_with/1` an exception,
  its reads raise it, as a read meeting the database away, or a missing
  table or grant, would, and once it gave `exit_with/1` a reason, its
  reads exit with it, as DBConnection's checkout does when the pool it
  checks out from is gone.
  """

  # Test support, outside the boundaries, like the other fixtures.
  use Boundary, top_level?: true, check: [in: false, out: false]

  alias Server.DomainEvents.{Feed, Position, StoredEvent}

  @doc "Makes this process's reads raise `exception`."
  @spec fail_with(Exception.t()) :: :ok
  def fail_with(exception) do
    _previous = Process.put({__MODULE__, :failure}, {:raise, exception})
    :ok
  end

  @doc "Makes this process's reads exit with `reason`."
  @spec exit_with(term()) :: :ok
  def exit_with(reason) do
    _previous = Process.put({__MODULE__, :failure}, {:exit, reason})
    :ok
  end

  @spec list_after(Position.t(), pos_integer()) :: {[StoredEvent.t()], Feed.horizon()}
  def list_after(position, limit) do
    case Process.get({__MODULE__, :failure}) do
      nil -> Feed.list_after(position, limit)
      {:raise, exception} -> raise exception
      {:exit, reason} -> exit(reason)
    end
  end
end
