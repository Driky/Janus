defmodule Server.DomainEventsFixture.HeldBackOnceFeed do
  @moduledoc """
  The read side of the outbox as `Server.DomainEvents.Feed` gives it,
  except that a process's first read finds nothing and says committed rows
  wait behind the visibility horizon, as when an older transaction is
  still open, and tells the process that called `report_to/0` so, with
  `:held_back_read`. Later reads read the outbox.
  """

  # Test support, outside the boundaries, like the other fixtures.
  use Boundary, top_level?: true, check: [in: false, out: false]

  alias Server.DomainEvents.{Feed, Position, StoredEvent}

  # The transaction ID of the horizon the first read reports.
  @horizon 1

  @doc """
  Makes the calling process the one told of the held back read, under
  this module's name, until it exits: for tests that are not async.
  """
  @spec report_to() :: :ok
  def report_to do
    true = Process.register(self(), __MODULE__)
    :ok
  end

  @spec list_after(Position.t(), pos_integer()) :: {[StoredEvent.t()], Feed.horizon()}
  def list_after(position, limit) do
    if Process.put({__MODULE__, :read?}, true),
      do: Feed.list_after(position, limit),
      else: held_back()
  end

  defp held_back do
    send(__MODULE__, :held_back_read)
    {[], {:held_back, @horizon}}
  end
end
