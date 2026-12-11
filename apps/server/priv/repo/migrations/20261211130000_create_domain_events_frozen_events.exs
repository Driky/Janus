defmodule Server.Repo.Migrations.CreateDomainEventsFrozenEvents do
  use Ecto.Migration

  # The Events whose domain events a consumer holds back behind a failed
  # critical handler (see Server.DomainEvents.FrozenEvents): at most one
  # frozen record per consumer and Event, the partial unique index, while
  # resumed ones stay for the audit trail. The other partial indexes serve
  # the retry job's read of the frozen Events due and the stream's claim of
  # the resume notices not sent yet.
  #
  # The stream messages held back for a frozen Event are parked stream
  # messages of their own reason, "held", tied to it by frozen_event_id, so
  # that retention, the fold, the listing, replay and dismissal keep working
  # for them. A held stream message has no crash count until the consumer's
  # stream crashes on it too many times in a row (see
  # Server.DomainEvents.ParkedStreamMessages.park/4): it then stays held,
  # with the crashes and the last crash's error. Only the held stream
  # message a critical handler failed on has an error otherwise. So crashes
  # is required on a crash record, and present on a held one only when it
  # crashed, and then with its error. Existing records were all parked
  # after crashes.
  #
  # Reverting drops every held stream message with the table it points at: a server
  # older than the frozen Events knows none.
  def up do
    execute """
    CREATE TABLE domain_events.frozen_events (
      id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
      consumer text NOT NULL,
      event_id uuid NOT NULL,
      status text NOT NULL CHECK (status IN ('frozen', 'resumed')),
      frozen_at timestamptz NOT NULL,
      resumed_at timestamptz,
      retries integer NOT NULL DEFAULT 0,
      next_retry_at timestamptz,
      retry_asked_at timestamptz,
      alerted_at timestamptz,
      last_error text,
      resume_sent_at timestamptz,
      updated_at timestamptz NOT NULL,
      CHECK ((status = 'resumed') = (resumed_at IS NOT NULL))
    )
    """

    execute """
    CREATE UNIQUE INDEX frozen_events_frozen_index
    ON domain_events.frozen_events (consumer, event_id)
    WHERE status = 'frozen'
    """

    execute """
    CREATE INDEX frozen_events_next_retry_index
    ON domain_events.frozen_events (next_retry_at)
    WHERE status = 'frozen'
    """

    execute """
    CREATE INDEX frozen_events_unsent_resume_index
    ON domain_events.frozen_events (consumer)
    WHERE status = 'resumed' AND resume_sent_at IS NULL
    """

    execute """
    ALTER TABLE domain_events.parked_stream_messages
      ADD COLUMN reason text NOT NULL DEFAULT 'crash' CHECK (reason IN ('crash', 'held')),
      ADD COLUMN frozen_event_id bigint REFERENCES domain_events.frozen_events (id),
      ALTER COLUMN crashes DROP NOT NULL,
      ALTER COLUMN error DROP NOT NULL,
      ADD CONSTRAINT parked_stream_messages_held_frozen_event_check
        CHECK ((reason = 'held') = (frozen_event_id IS NOT NULL)),
      ADD CONSTRAINT parked_stream_messages_crash_check
        CHECK (reason = 'held' OR (crashes IS NOT NULL AND error IS NOT NULL)),
      ADD CONSTRAINT parked_stream_messages_crashed_check
        CHECK (crashes IS NULL OR (crashes > 0 AND error IS NOT NULL))
    """

    execute "ALTER TABLE domain_events.parked_stream_messages ALTER COLUMN reason DROP DEFAULT"

    execute """
    CREATE INDEX parked_stream_messages_held_index
    ON domain_events.parked_stream_messages (frozen_event_id, transaction_id, sequence)
    WHERE status IN ('open', 'replaying')
    """
  end

  def down do
    execute "DELETE FROM domain_events.parked_stream_messages WHERE reason = 'held'"
    execute "DROP INDEX domain_events.parked_stream_messages_held_index"

    execute """
    ALTER TABLE domain_events.parked_stream_messages
      DROP CONSTRAINT parked_stream_messages_crashed_check,
      DROP CONSTRAINT parked_stream_messages_crash_check,
      DROP CONSTRAINT parked_stream_messages_held_frozen_event_check,
      ALTER COLUMN error SET NOT NULL,
      ALTER COLUMN crashes SET NOT NULL,
      DROP COLUMN frozen_event_id,
      DROP COLUMN reason
    """

    execute "DROP TABLE domain_events.frozen_events"
  end
end
