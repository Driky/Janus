defmodule Server.Repo.Migrations.AddScheduledEndIndexToEventPlanningEvents do
  use Ecto.Migration

  # The scheduled events by their end, the start plus the duration, then
  # their ID: the scheduler reads the ones whose end has passed, oldest end
  # first, a batch at a time. The end is computed in UTC with no time zone,
  # since an index takes only immutable expressions, which adding an
  # interval to a timestamptz is not. The repository's query repeats the
  # expression word for word, so the planner matches it.
  def change do
    create index(
             :events,
             [
               "((starts_at AT TIME ZONE 'UTC') + make_interval(mins => duration_minutes))",
               :id
             ],
             prefix: "event_planning",
             name: :events_scheduled_by_end_index,
             where: "status = 'scheduled'"
           )
  end
end
