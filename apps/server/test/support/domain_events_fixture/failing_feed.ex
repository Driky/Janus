defmodule Server.DomainEventsFixture.FailingFeed do
  @moduledoc """
  A read side of the outbox whose reads raise the exception the calling
  process gave `fail_with/1`, as a read meeting the database away, or a
  missing table or grant, would.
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
  def list_after(_position, _limit), do: raise(Process.get({__MODULE__, :exception}))
end
