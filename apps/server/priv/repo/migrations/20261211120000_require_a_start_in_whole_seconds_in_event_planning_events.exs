defmodule Server.Repo.Migrations.RequireAStartInWholeSecondsInEventPlanningEvents do
  use Ecto.Migration

  # An event's start in whole seconds, as its record reads it: a fraction,
  # which only SQL, a migration or a backfill could write, would make the
  # date read differ from the stored one, and the took place scheduler's
  # mark, conditional on the date read, would skip the event at every run.
  # A call for interest with no date has a null start, which the check
  # lets through. The start is truncated in UTC, with the form of
  # date_trunc that takes the zone, which Postgres marks immutable, as a
  # check's expression should be. Adding the check validates every stored
  # row, so the migration fails, naming the constraint, while any start
  # has a fraction; the repository never writes one, so none should.
  def change do
    create constraint(:events, :starts_at_in_whole_seconds,
             prefix: "event_planning",
             check: "starts_at = date_trunc('second', starts_at, 'UTC')"
           )
  end
end
