defmodule Server.DomainEventsFixture.FailingFeed do
  @moduledoc """
  The read side of the outbox as `Server.DomainEvents.Feed` gives it,
  except that once the calling process gave `fail_with/1` an exception,
  its reads raise it, as a read meeting the database away, or a missing
  table or grant, would.
  """

  # Test support, outside the boundaries, like the other fixtures.
  use Boundary, top_level?: true, check: [in: false, out: false]

  alias Server.DomainEvents.{Feed, Position, StoredEvent}

  @doc "Makes this process's reads raise `exception`."
  @spec fail_with(Exception.t()) :: :ok
  def fail_with(exception) do
    _previous = Process.put({__MODULE__, :exception}, exception)
    :ok
  end

  @spec list_after(Position.t(), pos_integer()) :: {[StoredEvent.t()], Feed.horizon()}
  def list_after(position, limit) do
    case Process.get({__MODULE__, :exception}) do
      nil -> Feed.list_after(position, limit)
      exception -> raise exception
    end
  end
end
