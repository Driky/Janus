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
  def up do
    execute "ALTER TABLE domain_events.frozen_events ADD COLUMN critical_failure_at timestamptz"

    execute """
    UPDATE domain_events.frozen_events
    SET critical_failure_at = frozen_at
    WHERE cause = 'critical_failure'
    """
  end

  def down do
    execute "ALTER TABLE domain_events.frozen_events DROP COLUMN critical_failure_at"
  end
end
