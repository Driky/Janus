defmodule Server.Repo.Migrations.AddPlaceToEventPlanningEvents do
  use Ecto.Migration

  # Where an event takes place, as its organizers write it, or null while
  # none is set. Nothing sets one yet: the story that lets the organizers
  # set it adds the rules a place must follow, and their checks.
  def change do
    alter table(:events, prefix: "event_planning") do
      add :place, :text
    end
  end
end
