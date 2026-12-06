defmodule Server.Repo.Migrations.CreateDomainEventsParkedStreamMessages do
  use Ecto.Migration

  # The stream messages a consumer's stream process crashed on too many
  # times in a row, parked so that the consumer moves past them (see
  # Server.DomainEvents.ParkedStreamMessages). A consumer parks a position
  # once: parking it again reopens the record. The record keeps what the
  # outbox row said at park time (type, envelope ID, the Event it is about),
  # and stays once closed, replayed or dismissed, for the audit trail.
  #
  # The partial index serves retention, which holds back the outbox from
  # the lowest position still open or replaying, and the listing of those;
  # the unique index serves the lookups by consumer and position.
  def up do
    execute """
    CREATE TABLE domain_events.parked_stream_messages (
      id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
      consumer text NOT NULL,
      transaction_id xid8 NOT NULL,
      sequence bigint NOT NULL,
      envelope_id uuid,
      type text,
      event_id uuid,
      error text NOT NULL,
      crashes integer NOT NULL,
      parked_at timestamptz NOT NULL,
      status text NOT NULL
        CHECK (status IN ('open', 'replaying', 'replayed', 'dismissed')),
      replays integer NOT NULL DEFAULT 0,
      replay_requested_at timestamptz,
      replay_requested_by text,
      replay_sent_at timestamptz,
      last_replay_error text,
      dismissed_by text,
      dismissal_reason text,
      closed_at timestamptz,
      updated_at timestamptz NOT NULL,
      UNIQUE (consumer, transaction_id, sequence)
    )
    """

    execute """
    CREATE INDEX parked_stream_messages_unclosed_position_index
    ON domain_events.parked_stream_messages (transaction_id, sequence)
    WHERE status IN ('open', 'replaying')
    """
  end

  def down do
    execute "DROP TABLE domain_events.parked_stream_messages"
  end
end
