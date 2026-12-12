defmodule Server.Repo.Migrations.AddTookPlaceAtToEventPlanningEvents do
  use Ecto.Migration

  # The instant an event was marked Took place, which its archiving delay
  # runs from: the scheduler's run writes it in the statement that marks
  # the event.
  #
  # The events that took place by that instant, then their ID: the
  # archiving job reads the ones whose archiving delay has passed, the one
  # marked first first, a batch at a time. The status is the literal of
  # the predicate, as the repository's query names it.
  def up do
    alter table(:events, prefix: "event_planning") do
      add :took_place_at, :timestamptz
    end

    create index(:events, [:took_place_at, :id],
             prefix: "event_planning",
             name: :events_took_place_by_took_place_at_index,
             where: "status = 'took_place'"
           )
  end

  def down do
    drop index(:events, [:took_place_at, :id],
           prefix: "event_planning",
           name: :events_took_place_by_took_place_at_index
         )

    alter table(:events, prefix: "event_planning") do
      remove :took_place_at
    end
  end
end
