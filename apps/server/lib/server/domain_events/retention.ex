defmodule Server.DomainEvents.Retention do
  @moduledoc """
  Deletes the outbox rows no consumer needs any more.
  """

  alias Server.Repo

  @prune """
  WITH last_row AS (
    SELECT transaction_id, sequence FROM domain_events.outbox
    ORDER BY transaction_id DESC, sequence DESC
    LIMIT 1
  ),
  doomed AS (
    SELECT outbox.sequence FROM domain_events.outbox, last_row
    WHERE (outbox.transaction_id, outbox.sequence) < (last_row.transaction_id, last_row.sequence)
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

    %{num_rows: deleted} = Repo.query!(@prune, [cutoff, batch_size])
    deleted
  end
end
