defmodule Server.DomainEvents.Outbox do
  @moduledoc """
  Appends domain events to `domain_events.outbox`, inside the caller's
  transaction.

  ## Sequence numbers in commit order

  A reader of the outbox (the SSE stream) resumes after the last sequence
  number it handled, so a number must never become visible after a higher
  one. An identity column alone does not ensure that: it hands out numbers
  when a row is inserted, so a transaction that took 5 can commit before
  one that took 4, and a reader resuming after 5 would skip 4 for good.

  Every append therefore first takes a transaction-scoped advisory lock on
  one fixed key. Appending transactions take turns from their append until
  they commit or roll back, so numbers become visible in the order they were
  handed out. The lock is taken as late as possible, after the command's own
  work, to keep that window short.

  Gaps are expected: a transaction that appends and then rolls back has
  used its numbers, and they are never handed out again. A reader must not
  wait for a missing number.
  """

  alias Server.DomainEvents.{Contract, OutboxRow, Published}
  alias Server.Repo

  # The key of the advisory lock that serializes appends until commit. Any
  # fixed bigint works, as long as nothing else locks it: this one is
  # "outbox" in ASCII.
  @append_lock_key 0x6F7574626F78

  @doc """
  Inserts one row per event, in list order, and returns the events as
  published, with the identity Postgres gave each row.
  """
  @spec append([struct()]) :: [Published.t()]
  def append([]), do: []

  def append(events) do
    rows = Enum.map(events, &%{type: Contract.type(&1), payload: Contract.payload(&1)})
    _locked = Repo.query!("SELECT pg_advisory_xact_lock($1)", [@append_lock_key])

    # Postgres inserts the rows of one statement, and returns them, in the
    # order given, so each returned row lines up with its event.
    {_count, inserted} =
      Repo.insert_all(OutboxRow, rows, returning: [:sequence, :event_id, :type, :occurred_at])

    Enum.zip_with(inserted, events, &published/2)
  end

  defp published(%OutboxRow{} = row, event) do
    %Published{
      sequence: row.sequence,
      event_id: row.event_id,
      type: row.type,
      occurred_at: row.occurred_at,
      event: event
    }
  end
end
