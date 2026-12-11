defmodule Server.Repo.Migrations.AllowDeclinedInEventPlanningParticipations do
  use Ecto.Migration

  # A participation is Interested, Going or Declined: Can't make it makes
  # a Person Declined. Withdrawn and Removed widen the check again with the
  # stories that add them.
  def up do
    drop constraint(:participations, :status_is_a_participation_status, prefix: "event_planning")

    create constraint(:participations, :status_is_a_participation_status,
             prefix: "event_planning",
             check: "status IN ('interested', 'going', 'declined')"
           )
  end

  # Fails while a Declined participation is stored, which the old rule
  # refuses: an older server makes nobody Declined, so it needs no revert
  # (see the README's rollback notes).
  def down do
    drop constraint(:participations, :status_is_a_participation_status, prefix: "event_planning")

    create constraint(:participations, :status_is_a_participation_status,
             prefix: "event_planning",
             check: "status IN ('interested', 'going')"
           )
  end
end
