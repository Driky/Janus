defmodule Server.Repo.Migrations.AddPlaceToEventPlanningEvents do
  use Ecto.Migration

  # Where an event takes place, as its organizers write it, or null while
  # none is set. The domain's Place holds the rules a place follows;
  # `require_a_trimmed_place_in_event_planning_events` checks those SQL can
  # say exactly, not blank and trimmed, and leaves the bound of 1024
  # graphemes to the domain, Postgres counting no graphemes.
  def change do
    alter table(:events, prefix: "event_planning") do
      add :place, :text
    end
  end
end
