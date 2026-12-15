defmodule Server.Repo.Migrations.AddLastBumpAtToEventPlanningDatePolls do
  use Ecto.Migration

  # The last bump instant of a poll a DatePollBumpDue was recorded for: the
  # instant the bump was due, in whole seconds as the deadline it counts
  # from. The scheduler's poll bump job writes it in the transaction that
  # records the domain event, and records one only for a later instant, so
  # a poll is bumped once for each.
  #
  # Null while none was recorded. The older server still serves while this
  # runs, and after a rollback: it opens polls without the column, which
  # reads as a poll never bumped, and it never bumps one, so what it
  # writes is right as it is.
  def change do
    alter table(:date_polls, prefix: "event_planning") do
      add :last_bump_at, :timestamptz
    end
  end
end
