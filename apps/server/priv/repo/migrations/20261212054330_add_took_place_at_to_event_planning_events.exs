defmodule Server.Repo.Migrations.AddTookPlaceAtToEventPlanningEvents do
  use Ecto.Migration

  # The instant an event was marked Took place, which its archiving delay
  # runs from: the scheduler's run writes it in the statement that marks
  # the event.
  #
  # Every event that took place before it, Done ones included, gets one:
  # the instant its EventTookPlace was recorded while the outbox keeps it,
  # or else its end, the start plus the duration, the earliest it could
  # have been marked. An event Took place gets its whole archiving delay
  # from there, and is archived once it has passed; a Done one stays Done.
  #
  # The check holds what the marking guarantees: an event that took place,
  # and every status past it (settling up, done), has the instant, and an
  # event before it has none, whatever writes the row.
  #
  # The events that took place by that instant, then their ID: the
  # archiving job reads the ones whose archiving delay has passed, the one
  # marked first first, a batch at a time. The status is the literal of
  # the predicate, as the repository's query names it.
  def up do
    alter table(:events, prefix: "event_planning") do
      add :took_place_at, :timestamptz
    end

    flush()

    execute """
    UPDATE event_planning.events AS event
    SET took_place_at = COALESCE(
      (SELECT min(row.occurred_at) FROM domain_events.outbox AS row
       WHERE row.type = 'EventTookPlace' AND row.payload_event_id = event.id::text),
      event.starts_at + make_interval(mins => event.duration_minutes)
    )
    WHERE event.status IN ('took_place', 'settling_up', 'done')
    """

    create constraint(:events, :took_place_at_once_took_place,
             prefix: "event_planning",
             check:
               "(status IN ('took_place', 'settling_up', 'done')) = (took_place_at IS NOT NULL)"
           )

    create index(:events, [:took_place_at, :id],
             prefix: "event_planning",
             name: :events_took_place_by_took_place_at_index,
             where: "status = 'took_place'"
           )
  end

  def down do
    drop constraint(:events, :took_place_at_once_took_place, prefix: "event_planning")

    drop index(:events, [:took_place_at, :id],
           prefix: "event_planning",
           name: :events_took_place_by_took_place_at_index
         )

    alter table(:events, prefix: "event_planning") do
      remove :took_place_at
    end
  end
end
