defmodule Server.DomainEvents.Outbox do
  @moduledoc """
  Appends domain events to `domain_events.outbox`, inside the caller's
  transaction.
  """

  alias Server.DomainEvents.{Contract, OutboxRow, Published}
  alias Server.Repo

  @doc """
  Inserts one row per event, in list order, and returns the events as
  published, with the identity Postgres gave each row.
  """
  @spec append([struct()]) :: [Published.t()]
  def append([]), do: []

  def append(events) do
    rows = Enum.map(events, &%{type: Contract.type(&1), payload: Contract.payload(&1)})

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
