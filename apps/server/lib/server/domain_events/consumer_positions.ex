defmodule Server.DomainEvents.ConsumerPositions do
  @moduledoc """
  The checkpoints of the outbox's durable consumers: for each consumer, by
  name, the `Server.DomainEvents.Position` of the last row it dealt with,
  which it saved itself, so that it resumes after it once it restarts
  rather than read the outbox from the start again.

  A consumer is named after the API client that reads the stream (the bot
  is `"bot"`), so the web layer decides who may move which checkpoint. A
  checkpoint is the consumer's own word: saving one replaces the one
  before, whether it is ahead or behind it, since a consumer that the
  stream sent back to the start (after a `400`) must be able to move its
  checkpoint backwards.
  """

  import Ecto.Query

  alias Server.DomainEvents.{ConsumerPositionRow, Position}
  alias Server.Repo

  @doc "The position `consumer` saved last, or `:none` when it saved none, or it was reset."
  @spec fetch(String.t()) :: {:ok, Position.t()} | :none
  def fetch(consumer) when is_binary(consumer) do
    case Repo.get(ConsumerPositionRow, consumer) do
      nil -> :none
      %ConsumerPositionRow{} = row -> {:ok, Position.of(row)}
    end
  end

  @doc """
  Saves `position` as the checkpoint of `consumer`, replacing the one
  before, whichever of the two comes first in the outbox.
  """
  @spec save(String.t(), Position.t()) :: :ok
  def save(consumer, %Position{} = position) when is_binary(consumer) do
    row = %ConsumerPositionRow{
      consumer: consumer,
      transaction_id: position.transaction_id,
      sequence: position.sequence,
      updated_at: DateTime.utc_now()
    }

    _row =
      Repo.insert!(row,
        on_conflict: {:replace, [:transaction_id, :sequence, :updated_at]},
        conflict_target: :consumer
      )

    :ok
  end

  @doc """
  Clears the checkpoint of `consumer`, so that it reads the outbox from
  the start, and returns the consumers it cleared: `[consumer]`, or `[]`
  when it had none. Clearing one that is already clear is no error.
  """
  @spec reset(String.t()) :: [String.t()]
  def reset(consumer) when is_binary(consumer) do
    query =
      from row in ConsumerPositionRow, where: row.consumer == ^consumer, select: row.consumer

    {_count, cleared} = Repo.delete_all(query)
    cleared
  end

  @doc """
  Clears the checkpoint of every consumer, so that each reads the outbox
  from the start, and returns the consumers it cleared, in name order.
  """
  @spec reset_all() :: [String.t()]
  def reset_all do
    {_count, cleared} = Repo.delete_all(from row in ConsumerPositionRow, select: row.consumer)
    Enum.sort(cleared)
  end
end
