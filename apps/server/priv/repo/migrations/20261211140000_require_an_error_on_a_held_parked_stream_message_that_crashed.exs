defmodule Server.Repo.Migrations.RequireAnErrorOnAHeldParkedStreamMessageThatCrashed do
  use Ecto.Migration

  # A held stream message the consumer's stream crashed on too many times
  # in a row (see Server.DomainEvents.ParkedStreamMessages.park/4) stays
  # held, and records the crashes and the last crash's error. So crashes is
  # required on a crash record, and present on a held one only when it
  # crashed, and then with its error.
  def up do
    execute """
    ALTER TABLE domain_events.parked_stream_messages
      ADD CONSTRAINT parked_stream_messages_crashed_check
        CHECK (crashes IS NULL OR (crashes > 0 AND error IS NOT NULL))
    """
  end

  def down do
    execute """
    ALTER TABLE domain_events.parked_stream_messages
      DROP CONSTRAINT parked_stream_messages_crashed_check
    """
  end
end
