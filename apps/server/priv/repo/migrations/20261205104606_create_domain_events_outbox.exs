defmodule Server.Repo.Migrations.CreateDomainEventsOutbox do
  use Ecto.Migration

  # The outbox of domain events, in the schema of the module that owns it
  # (one schema per module). sequence is the stream position that the SSE
  # stream will send as the event ID; event_id is a UUIDv7 that Postgres
  # generates. occurred_at is clock_timestamp(), the time of the row's own
  # insert, not now(), the start of its transaction: rows are inserted one
  # by one after the append lock, so it rises with sequence.
  # Server.DomainEvents.Outbox explains why sequence numbers become visible
  # in commit order and why gaps are expected. That order holds only while
  # every insert goes through Server.DomainEvents.Outbox.append/1, which
  # takes the append lock first; nothing here enforces it, so never insert
  # into this table any other way (raw SQL or a later data migration
  # included), or a reader can skip an event for good.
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
