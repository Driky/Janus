defmodule Server.Repo.Migrations.AddCriticalFailureAtToDomainEventsFrozenEvents do
  use Ecto.Migration

  # The instant a frozen record's freeze became a critical failure, from
  # which the retry job alerts the Janus admin once it has lasted
  # :alert_after (see Server.DomainEvents.FrozenEvents): its frozen_at for
  # an Event frozen after a critical failure, or the instant a frozen
  # record's cause turned critical_failure, for one frozen for order first.
  #
  # The records whose cause is critical_failure, resumed ones included, get
  # their frozen_at. For one frozen for order that turned since, the
  # instant it turned was not kept: frozen_at is the best instant known,
  # and only brings its alert earlier, never later. The records frozen for
  # order get none: they are out of the alert until a replay fails.
  #
  # The check holds what FrozenEvents guarantees: a record has the instant
  # exactly when its cause is critical_failure, whatever writes the row.
  #
  # During the forward deploy, the older server still serves until the new
  # one is healthy, and its freeze must still be recorded, as it was
  # through the deploy of the Event version: it writes no instant, so the
  # trigger fills one in where a row's cause is critical_failure and it
  # has none, its frozen_at for a freeze, the transaction's instant for a
  # record whose cause turned. An instant set once is kept: a write that
  # sets it to none keeps the one the row had, so the clock never moves.
  # FrozenEvents always writes the instant itself, so the trigger changes
  # none of its rows.
  def up do
    execute "ALTER TABLE domain_events.frozen_events ADD COLUMN critical_failure_at timestamptz"

    execute """
    UPDATE domain_events.frozen_events
    SET critical_failure_at = frozen_at
    WHERE cause = 'critical_failure'
    """

    execute """
    ALTER TABLE domain_events.frozen_events
      ADD CONSTRAINT critical_failure_at_once_critical_failure
        CHECK ((cause = 'critical_failure') = (critical_failure_at IS NOT NULL))
    """

    execute """
    CREATE FUNCTION domain_events.fill_critical_failure_at() RETURNS trigger
    LANGUAGE plpgsql AS $$
    BEGIN
      IF NEW.cause = 'critical_failure' AND NEW.critical_failure_at IS NULL THEN
        NEW.critical_failure_at :=
          CASE WHEN TG_OP = 'INSERT' THEN NEW.frozen_at
          ELSE COALESCE(OLD.critical_failure_at, now()) END;
      END IF;
      RETURN NEW;
    END
    $$
    """

    execute """
    CREATE TRIGGER fill_critical_failure_at
    BEFORE INSERT OR UPDATE ON domain_events.frozen_events
    FOR EACH ROW EXECUTE FUNCTION domain_events.fill_critical_failure_at()
    """
  end

  def down do
    execute "DROP TRIGGER fill_critical_failure_at ON domain_events.frozen_events"
    execute "DROP FUNCTION domain_events.fill_critical_failure_at()"
    execute "ALTER TABLE domain_events.frozen_events DROP COLUMN critical_failure_at"
  end
end
