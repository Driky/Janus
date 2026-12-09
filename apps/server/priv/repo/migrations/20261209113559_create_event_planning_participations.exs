defmodule Server.Repo.Migrations.CreateEventPlanningParticipations do
  use Ecto.Migration

  # One Person's part in one event, the Participation aggregate: one row
  # per event and Person, which the primary key holds, so of two
  # declarations of interest racing, the second insert finds the row and
  # stores nothing. The Person is a PersonId of the Identity context, which
  # owns Persons: no foreign key crosses into its schema. The status admits
  # exactly the statuses the domain produces so far; the stories that add
  # Going, Declined, Withdrawn and Removed widen the check.
  def change do
    create table(:participations, prefix: "event_planning", primary_key: false) do
      add :event_id,
          references(:events, type: :uuid, prefix: "event_planning", on_delete: :restrict),
          primary_key: true

      add :person_id, :uuid, primary_key: true
      add :status, :text, null: false

      timestamps(type: :utc_datetime_usec)
    end

    create constraint(:participations, :status_is_a_participation_status,
             prefix: "event_planning",
             check: "status IN ('interested')"
           )
  end
end
