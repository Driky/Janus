defmodule Server.Repo.Migrations.AddJoinedAtToEventPlanningParticipations do
  use Ecto.Migration

  # The instant a participant joined the roster, which orders it: a
  # participation stored by a decline is off the roster, and one that
  # declared interest after declining joins it again. Every participation
  # stored so far that is Interested or Going joined the roster when it
  # was stored, so it takes that instant; a Declined one has none.
  def up do
    alter table(:participations, prefix: "event_planning") do
      add :joined_at, :utc_datetime_usec
    end

    execute """
    UPDATE event_planning.participations
    SET joined_at = inserted_at
    WHERE status IN ('interested', 'going')
    """
  end

  # An older server orders the roster by the instant each participation
  # was stored (see the README's rollback notes).
  def down do
    alter table(:participations, prefix: "event_planning") do
      remove :joined_at
    end
  end
end
