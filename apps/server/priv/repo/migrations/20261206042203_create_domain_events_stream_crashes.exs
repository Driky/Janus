defmodule Server.Repo.Migrations.CreateDomainEventsStreamCrashes do
  use Ecto.Migration

  # The crash record of each durable consumer of the outbox: how many times
  # in a row its stream process crashed at one position, (transaction_id,
  # sequence), with the last crash's error (see
  # Server.DomainEvents.StreamCrashes). A consumer has at most one: a crash
  # at another position starts a new one, a checkpoint saved at or past it
  # deletes it, and so does parking the stream message it counts.
  def up do
    execute """
    CREATE TABLE domain_events.stream_crashes (
      consumer text PRIMARY KEY,
      transaction_id xid8 NOT NULL,
      sequence bigint NOT NULL,
      crashes integer NOT NULL CHECK (crashes > 0),
      error text NOT NULL,
      first_crashed_at timestamptz NOT NULL,
      last_crashed_at timestamptz NOT NULL
    )
    """
  end

  def down do
    execute "DROP TABLE domain_events.stream_crashes"
  end
end
