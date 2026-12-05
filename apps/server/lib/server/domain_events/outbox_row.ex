defmodule Server.DomainEvents.OutboxRow do
  @moduledoc """
  A row of `domain_events.outbox`. Postgres sets `sequence`, `event_id` and
  `occurred_at` when the row is inserted.
  """

  use Ecto.Schema

  @schema_prefix "domain_events"
  @primary_key {:sequence, :id, autogenerate: true}
  schema "outbox" do
    field :event_id, Ecto.UUID, read_after_writes: true
    field :type, :string
    field :payload, :map
    field :occurred_at, :utc_datetime_usec, read_after_writes: true
  end
end
