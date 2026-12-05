defmodule Server.DomainEvents.Outbox do
  @moduledoc """
  Appends domain events to `domain_events.outbox`, inside the caller's
  transaction.
  """

  alias Server.DomainEvents.{Contract, OutboxRow}
  alias Server.Repo

  @spec append([struct()]) :: :ok
  def append([]), do: :ok

  def append(events) do
    rows = Enum.map(events, &%{type: Contract.type(&1), payload: Contract.payload(&1)})
    {_count, _rows} = Repo.insert_all(OutboxRow, rows)
    :ok
  end
end
