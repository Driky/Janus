defmodule Server.Repo.Migrations.AddEventVersion do
  use Ecto.Migration

  # The Event version: how many domain events were recorded about an Event,
  # held on its row, and the version each outbox row about an Event carries
  # (see Server.EventPlanning.Infrastructure.EventVersions and
  # Server.DomainEvents.Outbox). The outbox rows already recorded about an
  # Event take the versions 1..n in outbox order, (transaction_id,
  # sequence), and each Event the highest of its own, 0 when none is
  # retained. The backfill writes event_version alone: it never sets
  # transaction_id (see Server.DomainEvents.OutboxRow).
  def up do
    execute "ALTER TABLE event_planning.events ADD COLUMN version bigint NOT NULL DEFAULT 0"
    execute "ALTER TABLE domain_events.outbox ADD COLUMN event_version bigint"

    execute """
    UPDATE domain_events.outbox AS outbox SET event_version = numbered.event_version
    FROM (
      SELECT sequence,
        row_number() OVER (
          PARTITION BY payload->>'event_id' ORDER BY transaction_id, sequence
        ) AS event_version
      FROM domain_events.outbox
      WHERE payload->>'event_id' IS NOT NULL
    ) AS numbered
    WHERE outbox.sequence = numbered.sequence
    """

    execute """
    UPDATE event_planning.events AS events SET version = highest.event_version
    FROM (
      SELECT payload->>'event_id' AS event_id, max(event_version) AS event_version
      FROM domain_events.outbox
      WHERE event_version IS NOT NULL
      GROUP BY payload->>'event_id'
    ) AS highest
    WHERE events.id::text = highest.event_id
    """

    # A row has an Event version exactly when its payload names an Event,
    # and one from 1: no row about an Event goes without its version,
    # whatever writes it.
    execute """
    ALTER TABLE domain_events.outbox ADD CONSTRAINT outbox_event_version_check
      CHECK ((event_version IS NOT NULL) = (payload->>'event_id' IS NOT NULL)
        AND (event_version IS NULL OR event_version >= 1))
    """

    # The ID of the Event a row is about, as its payload names it, kept in
    # a column of its own so the index below can hold it: Postgres reads
    # an index on an expression only together with the table row, while
    # it answers from an index on columns alone (an index-only scan).
    # Postgres computes it on every insert, so no writer sets it.
    execute """
    ALTER TABLE domain_events.outbox
      ADD COLUMN payload_event_id text GENERATED ALWAYS AS (payload->>'event_id') STORED
    """

    # One row per Event and version, which also serves the stream's and
    # the hold's check of whether a row is early (a row of the same Event
    # with a lower version at a later position) and the retry's check of
    # whether a head is ready. Those walk the index entries of every lower
    # version of the Event, so the entries carry the row's position: the
    # checks compare it in the index, and read no table row on the pages
    # vacuum has marked all visible. Included rather than keys, so the
    # uniqueness stays on the Event and its version.
    execute """
    CREATE UNIQUE INDEX outbox_event_version_index
    ON domain_events.outbox (payload_event_id, event_version)
    INCLUDE (transaction_id, sequence)
    """

    # Why an Event is frozen for a consumer: a critical handler failed
    # (every Event frozen so far), or the consumer met an early stream
    # message of it and the server holds it back to restore the Event's
    # order (see Server.DomainEvents.FrozenEvents). The default stays: during
    # the forward deploy the older server still serves until the new one is
    # healthy, and its freeze, which writes no cause and knows only critical
    # failures, must still be recorded.
    execute """
    ALTER TABLE domain_events.frozen_events
      ADD COLUMN cause text NOT NULL DEFAULT 'critical_failure'
        CHECK (cause IN ('critical_failure', 'out_of_order'))
    """

    # A parked stream message copies its outbox row's Event version, as it
    # copies the rest of the row: the head of a frozen Event is its held
    # stream message with the lowest Event version. Those parked before
    # take it from their row where it is still in the outbox.
    execute "ALTER TABLE domain_events.parked_stream_messages ADD COLUMN event_version bigint"

    execute """
    UPDATE domain_events.parked_stream_messages AS parked
    SET event_version = outbox.event_version
    FROM domain_events.outbox AS outbox
    WHERE (outbox.transaction_id, outbox.sequence) = (parked.transaction_id, parked.sequence)
      AND outbox.event_version IS NOT NULL
    """

    # The head is found by Event version, then position.
    execute "DROP INDEX domain_events.parked_stream_messages_held_index"

    execute """
    CREATE INDEX parked_stream_messages_held_index
    ON domain_events.parked_stream_messages
      (frozen_event_id, event_version, transaction_id, sequence)
    WHERE status IN ('open', 'replaying')
    """
  end

  def down do
    execute "DROP INDEX domain_events.parked_stream_messages_held_index"

    execute """
    CREATE INDEX parked_stream_messages_held_index
    ON domain_events.parked_stream_messages (frozen_event_id, transaction_id, sequence)
    WHERE status IN ('open', 'replaying')
    """

    execute "ALTER TABLE domain_events.parked_stream_messages DROP COLUMN event_version"
    execute "ALTER TABLE domain_events.frozen_events DROP COLUMN cause"
    execute "DROP INDEX domain_events.outbox_event_version_index"
    execute "ALTER TABLE domain_events.outbox DROP COLUMN payload_event_id"
    execute "ALTER TABLE domain_events.outbox DROP COLUMN event_version"
    execute "ALTER TABLE event_planning.events DROP COLUMN version"
  end
end
