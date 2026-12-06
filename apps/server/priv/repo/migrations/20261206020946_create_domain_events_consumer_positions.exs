defmodule Server.Repo.Migrations.CreateDomainEventsConsumerPositions do
  use Ecto.Migration

  # The checkpoint of each durable consumer of the outbox: the position,
  # (transaction_id, sequence), of the last row it dealt with, saved by the
  # consumer itself (see Server.DomainEvents.ConsumerPositions). It lives in
  # the outbox's schema, since it belongs to the same module. A consumer is
  # named after its API client (the bot is "bot"), and has at most one row.
  def up do
    execute """
    CREATE TABLE domain_events.consumer_positions (
      consumer text PRIMARY KEY,
      transaction_id xid8 NOT NULL,
      sequence bigint NOT NULL,
      updated_at timestamptz NOT NULL
    )
    """
  end

  def down do
    execute "DROP TABLE domain_events.consumer_positions"
  end
end
