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

  A save at or past the consumer's crash record
  (`Server.DomainEvents.StreamCrashes`) deletes it, and clearing a
  checkpoint deletes the crash record too, in the same transaction. The
  server itself saves a consumer's checkpoint when it parks a stream
  message, so the consumer resumes after it.
  """

  import Ecto.Query

  alias Server.DomainEvents.{ConsumerPositionRow, Position, StreamCrashRow}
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

  A position at or past the consumer's crash record
  (`Server.DomainEvents.StreamCrashes`) removes it, in the same
  transaction: the consumer got past the stream message it crashed on, so
  a later crash there is no longer one more in a row. A position before it
  leaves it.
  """
  @spec save(String.t(), Position.t()) :: :ok
  def save(consumer, %Position{} = position) when is_binary(consumer) do
    row = %ConsumerPositionRow{
      consumer: consumer,
      transaction_id: position.transaction_id,
      sequence: position.sequence,
      updated_at: DateTime.utc_now()
    }

    {:ok, :ok} =
      Repo.transact(fn ->
        _row =
          Repo.insert!(row,
            on_conflict: {:replace, [:transaction_id, :sequence, :updated_at]},
            conflict_target: :consumer
          )

        _deleted = Repo.delete_all(crashes_passed(consumer, position))
        {:ok, :ok}
      end)

    :ok
  end

  defp crashes_passed(consumer, position) do
    from crash in StreamCrashRow,
      where:
        crash.consumer == ^consumer and
          fragment(
            "(?, ?) <= (?::xid8, ?::bigint)",
            crash.transaction_id,
            crash.sequence,
            ^position.transaction_id,
            ^position.sequence
          )
  end

  @doc """
  Locks the checkpoint of `consumer`, in the caller's transaction, so that
  a write that takes the crash record or a parked record after it (a crash
  report) takes the locks in the order a save does: the checkpoint first,
  then the crash record. A consumer with no checkpoint has nothing to lock.
  """
  @spec lock(String.t()) :: :ok
  def lock(consumer) when is_binary(consumer) do
    _row =
      Repo.one(
        from row in ConsumerPositionRow,
          where: row.consumer == ^consumer,
          lock: "FOR UPDATE",
          select: row.consumer
      )

    :ok
  end

  @doc """
  Clears the checkpoint of `consumer`, so that it reads the outbox from
  the start, and returns the consumers it cleared: `[consumer]`, or `[]`
  when it had none. Clearing one that is already clear is no error. It
  removes the consumer's crash record too, in the same transaction: a
  consumer sent back to the start counts its crashes afresh.
  """
  @spec reset(String.t()) :: [String.t()]
  def reset(consumer) when is_binary(consumer) do
    query =
      from row in ConsumerPositionRow, where: row.consumer == ^consumer, select: row.consumer

    crashes = from crash in StreamCrashRow, where: crash.consumer == ^consumer

    {:ok, cleared} =
      Repo.transact(fn ->
        {_count, cleared} = Repo.delete_all(query)
        _deleted = Repo.delete_all(crashes)
        {:ok, cleared}
      end)

    cleared
  end

  @doc """
  Clears the checkpoint of every consumer, so that each reads the outbox
  from the start, and returns the consumers it cleared, in name order. It
  removes every crash record too, in the same transaction.
  """
  @spec reset_all() :: [String.t()]
  def reset_all do
    {:ok, cleared} =
      Repo.transact(fn ->
        {_count, cleared} =
          Repo.delete_all(from row in ConsumerPositionRow, select: row.consumer)

        _deleted = Repo.delete_all(StreamCrashRow)
        {:ok, cleared}
      end)

    Enum.sort(cleared)
  end
end
