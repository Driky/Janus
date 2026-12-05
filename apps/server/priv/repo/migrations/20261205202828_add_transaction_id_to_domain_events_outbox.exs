defmodule Server.Repo.Migrations.AddTransactionIdToDomainEventsOutbox do
  use Ecto.Migration

  # Each outbox row records the ID of the top-level transaction that wrote
  # it, and readers order the outbox by (transaction_id, sequence) behind a
  # visibility horizon instead of taking turns under an append lock (see
  # Server.DomainEvents.Feed). pg_current_xact_id() returns the top-level
  # transaction's ID even inside a savepoint, and is 64 bits wide, so it
  # never wraps around.
  #
  # The rows already there were committed under the old append lock, in
  # sequence order. They land in transaction 0, which no transaction of
  # this database ever has, so they sort first, by sequence, before every
  # row recorded from now on. Only then does the default become the
  # writer's transaction ID. A row must always take that default: setting
  # transaction_id by hand can put a row behind a position a reader has
  # already passed, and that reader skips it for good.
  def up do
    execute "ALTER TABLE domain_events.outbox ADD COLUMN transaction_id xid8 NOT NULL DEFAULT '0'"

    execute "ALTER TABLE domain_events.outbox ALTER COLUMN transaction_id SET DEFAULT pg_current_xact_id()"

    execute "CREATE INDEX outbox_transaction_id_sequence_index ON domain_events.outbox (transaction_id, sequence)"
  end

  def down do
    execute "DROP INDEX domain_events.outbox_transaction_id_sequence_index"
    execute "ALTER TABLE domain_events.outbox DROP COLUMN transaction_id"
  end
end
