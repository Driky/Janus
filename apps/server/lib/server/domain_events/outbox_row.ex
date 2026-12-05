defmodule Server.DomainEvents.OutboxRow do
  @moduledoc """
  A row of `domain_events.outbox`. Postgres sets `sequence`, `event_id` and
  `occurred_at` when the row is inserted.

  Insert rows only through `Server.DomainEvents.Outbox.append/1`, never
  with `Repo.insert`, `insert_all` or raw SQL, in a migration or backfill
  included. `append/1` takes the append lock first, and that lock alone
  makes sequence numbers become visible in commit order: nothing in the
  database enforces it. An insert that skips it can commit a lower number
  after a higher one, and a reader of the outbox resuming after the higher
  one skips that event for good, silently.
  """

  use Ecto.Schema

  @schema_prefix "domain_events"
  @primary_key {:sequence, :id, autogenerate: true}
  schema "outbox" do
    field :transaction_id, :integer, read_after_writes: true
    field :event_id, Ecto.UUID, read_after_writes: true
    field :type, :string
    field :payload, :map
    field :occurred_at, :utc_datetime_usec, read_after_writes: true
  end
end
