defmodule Server.DomainEvents.Retention do
  @moduledoc """
  Deletes the outbox rows no consumer needs any more.
  """

  use GenServer

  require Logger

  alias Server.DomainEvents.{Feed, Position}
  alias Server.Repo

  # Emitted once per run that deleted rows; ServerWeb.Telemetry sums it.
  @deleted_event [:server, :domain_events, :retention, :deleted]
  # Emitted once per run for each consumer whose checkpoint holds back
  # rows past the window; ServerWeb.Telemetry counts it.
  @held_back_event [:server, :domain_events, :retention, :held_back]

  @prune """
  WITH bound AS (
    SELECT transaction_id, sequence FROM (
      (SELECT transaction_id, sequence FROM domain_events.outbox
       ORDER BY transaction_id DESC, sequence DESC
       LIMIT 1)
      UNION ALL
      SELECT transaction_id, sequence FROM domain_events.consumer_positions
    ) AS candidates
    ORDER BY transaction_id, sequence
    LIMIT 1
  ),
  doomed AS (
    SELECT outbox.sequence FROM domain_events.outbox, bound
    WHERE (outbox.transaction_id, outbox.sequence) < (bound.transaction_id, bound.sequence)
      AND outbox.occurred_at < $1
    ORDER BY outbox.transaction_id, outbox.sequence
    LIMIT $2
  )
  DELETE FROM domain_events.outbox WHERE sequence IN (SELECT sequence FROM doomed)
  """

  # The consumers whose checkpoint keeps rows past the window: a row past
  # the checkpoint, so one the consumer has not read, recorded before the
  # cutoff, and not the outbox's last row, which stays anyway.
  @held_back """
  SELECT checkpoint.consumer, checkpoint.transaction_id, checkpoint.sequence,
    checkpoint.updated_at
  FROM domain_events.consumer_positions AS checkpoint
  WHERE EXISTS (
    SELECT FROM domain_events.outbox
    WHERE (outbox.transaction_id, outbox.sequence) >
        (checkpoint.transaction_id, checkpoint.sequence)
      AND (outbox.transaction_id, outbox.sequence) < (
        SELECT transaction_id, sequence FROM domain_events.outbox
        ORDER BY transaction_id DESC, sequence DESC
        LIMIT 1
      )
      AND outbox.occurred_at < $1
  )
  ORDER BY checkpoint.consumer
  """

  @typedoc """
  - `:window`: how long a row is kept at least, in ms.
  - `:interval`: the time between two runs, in ms.
  - `:first_run`: the time from the start to the first run, in ms.
  - `:batch_size`: the most rows one statement deletes.
  """
  @type option ::
          {:window, non_neg_integer()}
          | {:interval, pos_integer()}
          | {:first_run, non_neg_integer()}
          | {:batch_size, pos_integer()}

  @spec start_link([option()]) :: GenServer.on_start()
  def start_link(options), do: GenServer.start_link(__MODULE__, options)

  @impl GenServer
  def init(options) do
    _timer = Process.send_after(self(), :run, Keyword.fetch!(options, :first_run))
    {:ok, Keyword.take(options, [:window, :interval, :batch_size])}
  end

  @impl GenServer
  def handle_info(:run, options) do
    interval = Keyword.fetch!(options, :interval)
    :ok = run(options, interval)
    _timer = Process.send_after(self(), :run, interval)
    {:noreply, options}
  end

  defp run(options, interval) do
    _deleted = prune([now: DateTime.utc_now()] ++ options)
    :ok
  rescue
    error -> report_failure(error, __STACKTRACE__, interval)
  end

  # The database away for a moment (Postgres restarting, the pool out of
  # connections) is routine. Any other failure (a missing table or grant,
  # a bug) would fail the same way again: a crash would only restart the
  # process, and its first run, so it is logged as an error and tried
  # again at the next interval, where it stays visible.
  defp report_failure(error, stacktrace, interval) do
    if Feed.retryable?(error) do
      Logger.warning(
        "outbox retention could not run, the database is away; it tries again in " <>
          "#{interval} ms: " <> Exception.message(error)
      )
    else
      Logger.error(
        "outbox retention failed; it tries again in #{interval} ms: " <>
          Exception.format(:error, error, stacktrace)
      )
    end
  end

  @doc "Deletes the rows older than the window, and returns how many it deleted."
  @spec prune(keyword()) :: non_neg_integer()
  def prune(options) do
    window = Keyword.fetch!(options, :window)
    # A batch size of 0 or less never ends the loop below.
    batch_size = Keyword.fetch!(options, :batch_size)

    if not (is_integer(batch_size) and batch_size > 0),
      do:
        raise(ArgumentError, "batch_size must be a positive integer, got: #{inspect(batch_size)}")

    now = Keyword.fetch!(options, :now)
    cutoff = DateTime.add(now, -window, :millisecond)

    deleted = delete_batches(cutoff, batch_size, 0)
    if deleted > 0, do: report_deleted(deleted, cutoff)
    report_held_back(cutoff)
    deleted
  end

  defp report_held_back(cutoff) do
    %{rows: rows} = Repo.query!(@held_back, [cutoff])

    for [consumer, transaction_id, sequence, saved_at] <- rows do
      position = %Position{transaction_id: transaction_id, sequence: sequence}

      Logger.warning(
        "outbox retention keeps rows recorded before #{DateTime.to_iso8601(cutoff)} that " <>
          "consumer #{consumer} has not read: its checkpoint, position " <>
          "#{Position.to_string(position)}, was last saved at " <>
          "#{DateTime.to_iso8601(saved_at)}. If that consumer is gone for good, clear its " <>
          "checkpoint with bin/server eval " <>
          ~s|'Server.Release.reset_consumer_positions("#{consumer}")'|
      )

      :telemetry.execute(@held_back_event, %{count: 1}, %{
        consumer: consumer,
        position: Position.to_string(position)
      })
    end

    :ok
  end

  defp report_deleted(deleted, cutoff) do
    Logger.info(
      "outbox retention deleted #{deleted} rows recorded before " <>
        "#{DateTime.to_iso8601(cutoff)}, which every consumer with a checkpoint had read"
    )

    :telemetry.execute(@deleted_event, %{count: deleted}, %{})
  end

  # Each batch is a statement of its own, which computes its bound afresh.
  defp delete_batches(cutoff, batch_size, deleted_before) do
    %{num_rows: deleted} = Repo.query!(@prune, [cutoff, batch_size])

    if deleted < batch_size,
      do: deleted_before + deleted,
      else: delete_batches(cutoff, batch_size, deleted_before + deleted)
  end
end
