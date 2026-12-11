defmodule Server.Repo.Migrations.AllowGoingInEventPlanningParticipations do
  use Ecto.Migration

  # A participation is Interested or Going: confirming attendance makes an
  # Interested participant Going. Declined, Withdrawn and Removed widen the
  # check again with the stories that add them.
  def up do
    drop constraint(:participations, :status_is_a_participation_status, prefix: "event_planning")

    create constraint(:participations, :status_is_a_participation_status,
             prefix: "event_planning",
             check: "status IN ('interested', 'going')"
           )
  end

  # Fails while a Going participation is stored, which the old rule
  # refuses: an older server makes nobody Going, so it needs no revert
  # (see the README's rollback notes).
  def down do
    drop constraint(:participations, :status_is_a_participation_status, prefix: "event_planning")

    create constraint(:participations, :status_is_a_participation_status,
             prefix: "event_planning",
             check: "status IN ('interested')"
           )
  end
end
