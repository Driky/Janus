defmodule Server.Repo.Migrations.CreateDomainEventsOutbox do
  use Ecto.Migration

  # The outbox of domain events, in the schema of the module that owns it
  # (one schema per module). event_id is a UUIDv7 that Postgres generates.
  # occurred_at is clock_timestamp(), the time of the row's own insert, not
  # now(), the start of its transaction: rows are inserted one by one, so
  # it rises with sequence within a transaction, but not across
  # transactions, which commit in any order.
  # AddTransactionIdToDomainEventsOutbox adds transaction_id, and readers
  # order the outbox by (transaction_id, sequence) (see
  # Server.DomainEvents.Feed); a row must take that column's default, so
  # never set it in raw SQL or a later data migration.
  def up do
    execute "CREATE SCHEMA domain_events"

    execute """
    CREATE TABLE domain_events.outbox (
      sequence bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
      event_id uuid NOT NULL UNIQUE DEFAULT uuidv7(),
      type text NOT NULL,
      payload jsonb NOT NULL,
      occurred_at timestamptz NOT NULL DEFAULT clock_timestamp()
    )
    """
  end

  def down do
    execute "DROP TABLE domain_events.outbox"
    execute "DROP SCHEMA domain_events"
  end
end
