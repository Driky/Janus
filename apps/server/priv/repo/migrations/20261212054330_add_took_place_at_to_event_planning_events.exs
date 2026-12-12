defmodule Server.Repo.Migrations.AddTookPlaceAtToEventPlanningEvents do
  use Ecto.Migration

  # The instant an event was marked Took place, which its archiving delay
  # runs from: the scheduler's run writes it in the statement that marks
  # the event.
  def up do
    alter table(:events, prefix: "event_planning") do
      add :took_place_at, :timestamptz
    end
  end

  def down do
    alter table(:events, prefix: "event_planning") do
      remove :took_place_at
    end
  end
end
