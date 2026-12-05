defmodule Server.DomainEvents.Outbox do
  @moduledoc """
  Appends domain events to `domain_events.outbox`, inside the caller's
  transaction.

  Appends take no lock: concurrent commands that record events never wait
  on each other. Each row records the ID of the transaction that wrote it,
  and the reader of the outbox orders rows by it.

  Gaps are expected: a transaction that appends and then rolls back has
  used its numbers, and they are never handed out again. A reader must not
  wait for a missing number.
  """

  require Logger

  alias Server.DomainEvents.{Contract, OutboxRow, Published}
  alias Server.Repo

  @doc """
  Inserts one row per event, in list order, and returns the events as
  published, with the identity Postgres gave each row.
  """
  @spec append([struct()]) :: [Published.t()]
  def append([]), do: []

  def append(events) do
    rows = Enum.map(events, &%OutboxRow{type: Contract.type(&1), payload: Contract.payload(&1)})

    # One insert per event, in list order, so each row is paired with its
    # own event without relying on the order a multi-row RETURNING gives.
    Enum.zip_with(rows, events, &published(Repo.insert!(&1), &2))
  end

  @doc """
  Folds the outbox into transaction 0 after a restore, and returns how
  many rows it moved. See `Server.DomainEvents.adopt_restored_rows/0`.
  """
  @spec adopt_restored_rows() :: non_neg_integer()
  def adopt_restored_rows do
    # One statement, so the check and the fold share one snapshot. As in
    # Server.DomainEvents.Feed.foreign?/1, the rows of the running
    # transaction itself are not another database's: that only happens in
    # tests, under the SQL sandbox.
    %{num_rows: moved} =
      Repo.query!("""
      UPDATE domain_events.outbox SET transaction_id = '0'
      WHERE transaction_id <> '0'
        AND EXISTS (
          SELECT FROM domain_events.outbox
          WHERE transaction_id >= pg_snapshot_xmax(pg_current_snapshot())
            AND transaction_id IS DISTINCT FROM pg_current_xact_id_if_assigned()
        )
      """)

    if moved > 0 do
      Logger.warning(
        "moved #{moved} outbox rows into transaction 0: the outbox holds rows of another " <>
          "database (was it restored into a new Postgres cluster?)"
      )
    end

    moved
  end

  defp published(%OutboxRow{} = row, event) do
    %Published{
      transaction_id: row.transaction_id,
      sequence: row.sequence,
      event_id: row.event_id,
      type: row.type,
      occurred_at: row.occurred_at,
      event: event
    }
  end
end
