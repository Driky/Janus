defmodule Server.DomainEvents.StreamCrashes do
  @moduledoc """
  The crash records of the outbox's durable consumers: for each consumer,
  how many times in a row its stream process crashed while it handled the
  stream message at one position, as the consumer reports it.
  """

  alias Server.DomainEvents.Position
  alias Server.Repo

  @typedoc "What a report did: the crashes counted in a row at the position, and whether it parked it."
  @type report :: %{crashes: pos_integer(), parked: boolean()}

  @doc """
  Counts a crash of `consumer`'s stream process at `position`, with its
  `error`.
  """
  @spec report(String.t(), Position.t(), String.t()) :: {:ok, report()}
  def report(consumer, %Position{} = position, error)
      when is_binary(consumer) and is_binary(error) do
    {:ok, crashes} = Repo.transact(fn -> {:ok, count(consumer, position, error)} end)
    {:ok, %{crashes: crashes, parked: false}}
  end

  # One statement, so two reports at once cannot both start the count
  # over: a crash at the position of the consumer's record adds to it, a
  # crash anywhere else starts a new record there.
  @count """
  INSERT INTO domain_events.stream_crashes AS crash
    (consumer, transaction_id, sequence, crashes, error, first_crashed_at, last_crashed_at)
  VALUES ($1, $2::xid8, $3, 1, $4, $5, $5)
  ON CONFLICT (consumer) DO UPDATE SET
    crashes = CASE WHEN (crash.transaction_id, crash.sequence) = (EXCLUDED.transaction_id, EXCLUDED.sequence)
      THEN crash.crashes + 1 ELSE 1 END,
    first_crashed_at = CASE WHEN (crash.transaction_id, crash.sequence) = (EXCLUDED.transaction_id, EXCLUDED.sequence)
      THEN crash.first_crashed_at ELSE EXCLUDED.first_crashed_at END,
    transaction_id = EXCLUDED.transaction_id,
    sequence = EXCLUDED.sequence,
    error = EXCLUDED.error,
    last_crashed_at = EXCLUDED.last_crashed_at
  RETURNING crashes
  """

  defp count(consumer, position, error) do
    %{rows: [[crashes]]} =
      Repo.query!(@count, [
        consumer,
        position.transaction_id,
        position.sequence,
        error,
        DateTime.utc_now()
      ])

    crashes
  end
end
