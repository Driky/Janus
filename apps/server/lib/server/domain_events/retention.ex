defmodule Server.DomainEvents.Retention do
  @moduledoc """
  Deletes the outbox rows no consumer needs any more.
  """

  require Logger

  alias Server.Repo

  # Emitted once per run that deleted rows; ServerWeb.Telemetry sums it.
  @deleted_event [:server, :domain_events, :retention, :deleted]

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

  @doc "Deletes the rows older than the window, and returns how many it deleted."
  @spec prune(keyword()) :: non_neg_integer()
  def prune(options) do
    window = Keyword.fetch!(options, :window)
    batch_size = Keyword.fetch!(options, :batch_size)
    now = Keyword.fetch!(options, :now)
    cutoff = DateTime.add(now, -window, :millisecond)

    deleted = delete_batches(cutoff, batch_size, 0)
    if deleted > 0, do: report_deleted(deleted, cutoff)
    deleted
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
