defmodule Server.DomainEvents.Consumer do
  @moduledoc """
  A durable consumer of the outbox that runs in the server: it hands every
  domain event past its checkpoint to its handler
  (`Server.DomainEvents.ConsumerHandler`), in reading order.
  """

  alias Server.DomainEvents.{ConsumerPositions, Feed, Position}

  @default_batch_size 100

  @doc """
  Hands every domain event past the checkpoint of `consumer` to `handler`,
  once.
  """
  @spec catch_up(String.t(), module(), keyword()) :: :ok
  def catch_up(consumer, handler, options \\ []) do
    batch_size = Keyword.get(options, :batch_size, @default_batch_size)

    position =
      case ConsumerPositions.fetch(consumer) do
        {:ok, position} -> position
        :none -> Position.start()
      end

    {events, _horizon} = Feed.list_after(position, batch_size)

    Enum.each(events, fn event ->
      :ok = handler.handle(event)
      :ok = ConsumerPositions.save(consumer, Position.of(event))
    end)
  end
end
