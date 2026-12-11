defmodule Server.DomainEvents.OutboxRow do
  @moduledoc """
  A row of `domain_events.outbox`. Postgres sets `transaction_id`,
  `sequence`, `event_id` and `occurred_at` when the row is inserted.
  `event_version` is the Event version of a domain event about an Event,
  nil for one about no Event. `payload_event_id` is the ID of that Event,
  as the payload names it: Postgres computes it from `payload`, and no
  writer sets it.

  Never set `transaction_id` explicitly, with `Repo.insert`, `insert_all`
  or raw SQL, in a migration or backfill included: a row must take the
  column's default, `pg_current_xact_id()`, the ID of the transaction that
  writes it. Readers order the outbox by `(transaction_id, sequence)` and
  only read past the visibility horizon (see `Server.DomainEvents.Feed`),
  which holds only while each row carries its own writer's ID: a row given
  a lower one can land behind a position a reader has already passed, and
  that reader skips it for good, silently. Nothing in the database
  enforces it. The one exception is
  `Server.DomainEvents.adopt_restored_rows/0`, which folds rows restored
  from another database into transaction 0.
  """

  use Ecto.Schema

  @schema_prefix "domain_events"
  @primary_key {:sequence, :id, autogenerate: true}
  schema "outbox" do
    field :transaction_id, :integer, read_after_writes: true
    field :event_id, Ecto.UUID, read_after_writes: true
    field :event_version, :integer
    field :payload_event_id, :string, read_after_writes: true, writable: :never
    field :type, :string
    field :payload, :map
    field :occurred_at, :utc_datetime_usec, read_after_writes: true
  end
end
