defmodule Server.DomainEvents.ParkedStreamMessages do
  @moduledoc """
  The parked stream messages of the outbox's durable consumers: the stream
  messages a consumer's stream process crashed on too many times in a row
  (see `Server.DomainEvents.StreamCrashes`), which the consumer moved past.
  """

  import Ecto.Query

  alias Server.DomainEvents.{ParkedStreamMessageRow, Position}
  alias Server.Repo

  @doc """
  Parks the stream message at `position` for `consumer`, with the `error`
  and the number of `crashes` that parked it. It runs in the caller's
  transaction.
  """
  @spec park(String.t(), Position.t(), String.t(), pos_integer()) :: ParkedStreamMessageRow.t()
  def park(consumer, %Position{} = position, error, crashes) do
    now = DateTime.utc_now()

    Repo.insert!(%ParkedStreamMessageRow{
      consumer: consumer,
      transaction_id: position.transaction_id,
      sequence: position.sequence,
      error: error,
      crashes: crashes,
      parked_at: now,
      status: "open",
      updated_at: now
    })
  end

  @doc """
  The parked stream messages, in the order of their positions.

  Options:

    * `:consumer`: only that consumer's.
  """
  @spec list(keyword()) :: [ParkedStreamMessageRow.t()]
  def list(options \\ []) do
    query =
      from parked in ParkedStreamMessageRow,
        order_by: [parked.consumer, parked.transaction_id, parked.sequence]

    query =
      case Keyword.fetch(options, :consumer) do
        {:ok, consumer} -> where(query, [parked], parked.consumer == ^consumer)
        :error -> query
      end

    Repo.all(query)
  end
end
