defmodule Server.Repo.Migrations.AllowWithdrawnInEventPlanningParticipations do
  use Ecto.Migration

  # A participation is Interested, Going, Declined or Withdrawn: Withdraw
  # makes a participant on the roster Withdrawn, off it, so it holds no
  # instant it joined the roster. Removed widens the check again with the
  # story that adds it.
  def up do
    drop constraint(:participations, :status_is_a_participation_status, prefix: "event_planning")

    create constraint(:participations, :status_is_a_participation_status,
             prefix: "event_planning",
             check: "status IN ('interested', 'going', 'declined', 'withdrawn')"
           )
  end

  # Fails while a Withdrawn participation is stored, which the old rule
  # refuses: an older server makes nobody Withdrawn, so it needs no revert
  # (see the README's rollback notes).
  def down do
    drop constraint(:participations, :status_is_a_participation_status, prefix: "event_planning")

    create constraint(:participations, :status_is_a_participation_status,
             prefix: "event_planning",
             check: "status IN ('interested', 'going', 'declined')"
           )
  end
end
