defmodule Server.DomainEvents.StreamCrashes do
  @moduledoc """
  The crash records of the outbox's durable consumers: for each consumer,
  how many times in a row its stream process crashed while it handled the
  stream message at one position, as the consumer reports it
  (`reportStreamCrash`), in `domain_events.stream_crashes`, one row per
  consumer at most.

  Crashes are counted, not starts at one checkpoint: on a quiet outbox
  every deploy of the consumer starts at the same checkpoint with nothing
  crashing. The consumer knows which stream message it crashed on, and the
  server keeps the count, since the consumer's process loses its memory on
  a restart. Only crashes in a row at one position count: a crash at
  another position starts a new record, a checkpoint saved at or past the
  record's position deletes it (`Server.DomainEvents.ConsumerPositions`),
  and so does clearing the consumer's checkpoint.

  The crash that reaches `:park_after_crashes` (3 in `config/config.exs`)
  parks the stream message (`Server.DomainEvents.ParkedStreamMessages`),
  saves the consumer's checkpoint at its position, so it resumes after it,
  and deletes the crash record, in one transaction; the error log and the
  telemetry event come once it has committed. A consumer that runs in the
  server (`server:...`) saves forward only
  (`ConsumerPositions.advance/2`), keeping a later checkpoint another
  server saved; an API client's checkpoint is replaced
  (`ConsumerPositions.save/2`). The crash record is written before the
  checkpoint, the order a checkpoint's save takes their row locks in.
  """

  import Ecto.Query

  alias Server.DomainEvents.{ConsumerPositions, ParkedStreamMessages, Position, StreamCrashRow}
  alias Server.Repo

  @default_park_after_crashes 3

  @typedoc "What a report did: the crashes counted in a row at the position, and whether it parked it."
  @type report :: %{crashes: pos_integer(), parked: boolean()}

  @doc """
  Counts a crash of `consumer`'s stream process at `position`, with its
  `error`. The crash that reaches `:park_after_crashes` in a row at one
  position parks the stream message there
  (`Server.DomainEvents.ParkedStreamMessages`), saves the consumer's
  checkpoint at it (forward only for a consumer that runs in the server,
  see the moduledoc), so the consumer resumes after it, and removes the
  crash record, all in one transaction.
  """
  @spec report(String.t(), Position.t(), String.t()) :: {:ok, report()}
  def report(consumer, %Position{} = position, error)
      when is_binary(consumer) and is_binary(error) do
    case Repo.transact(fn -> {:ok, record(consumer, position, error)} end) do
      # Announced once the transaction committed, never inside it: a
      # rollback would leave an alert about a stream message never parked.
      {:ok, {:parked, parked, notices}} ->
        :ok = ParkedStreamMessages.announce_parked(parked, notices)
        {:ok, %{crashes: parked.crashes, parked: true}}

      {:ok, {:counted, crashes}} ->
        {:ok, %{crashes: crashes, parked: false}}
    end
  end

  # The crash record is written first and the checkpoint after it, the
  # order a checkpoint's save (`ConsumerPositions`) takes their row locks
  # in, so a server parking here never deadlocks with another saving the
  # checkpoint at or past it.
  defp record(consumer, position, error) do
    crashes = count(consumer, position, error)

    if crashes >= park_after_crashes() do
      {parked, notices} = ParkedStreamMessages.park(consumer, position, error, crashes)
      :ok = save_checkpoint(consumer, position)
      _deleted = Repo.delete_all(from crash in StreamCrashRow, where: crash.consumer == ^consumer)
      {:parked, parked, notices}
    else
      {:counted, crashes}
    end
  end

  # A consumer that runs in the server (its name has the "server:" prefix,
  # which no API client's has) saves forward only, as it does after each
  # domain event: two servers side by side during a rolling deploy both
  # run it, and the one that parks a domain event behind the checkpoint
  # the other saved further along must not move it back. An API client's
  # checkpoint is replaced, as the bot's stream saves it.
  defp save_checkpoint("server:" <> _name = consumer, position),
    do: ConsumerPositions.advance(consumer, position)

  defp save_checkpoint(client, position), do: ConsumerPositions.save(client, position)

  defp park_after_crashes do
    :janus_server
    |> Application.get_env(__MODULE__, [])
    |> Keyword.get(:park_after_crashes, @default_park_after_crashes)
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
