defmodule Server.DomainEventsFixture.OvertakingFeed do
  @moduledoc """
  The read side of the outbox as `Server.DomainEvents.Feed` gives it,
  except that once the calling process gave `overtake/2` a consumer and a
  position, its first read then saves that consumer's checkpoint at that
  position before it answers, as a second server running the same
  consumer side by side, further along, would.
  """

  # Test support, outside the boundaries, like the other fixtures.
  use Boundary, top_level?: true, check: [in: false, out: false]

  alias Server.DomainEvents.{ConsumerPositions, Feed, Position, StoredEvent}

  @doc "Makes this process's next read save the checkpoint of `consumer` at `position` first."
  @spec overtake(String.t(), Position.t()) :: :ok
  def overtake(consumer, %Position{} = position) do
    _previous = Process.put({__MODULE__, :overtake}, {consumer, position})
    :ok
  end

  @spec list_after(Position.t(), pos_integer()) :: {[StoredEvent.t()], Feed.horizon()}
  def list_after(position, limit) do
    read = Feed.list_after(position, limit)

    case Process.delete({__MODULE__, :overtake}) do
      nil -> :ok
      {consumer, ahead} -> ConsumerPositions.save(consumer, ahead)
    end

    read
  end
end
