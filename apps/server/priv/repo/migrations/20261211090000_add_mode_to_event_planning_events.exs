defmodule Server.Repo.Migrations.AddModeToEventPlanningEvents do
  use Ecto.Migration

  # How an event starts, chosen when it is drafted: fixed_date, or
  # call_for_interest, which may carry a tentative date or none. A fixed
  # date always has a schedule. A draft request keeps the mode it asked
  # for, since a key names one draft, its mode included.
  #
  # Before the mode, the schedule stated it: a row with none was a call for
  # interest, one with a schedule a fixed date, which is what the rows
  # already stored are given.
  def up do
    for table <- [:events, :draft_requests] do
      alter table(table, prefix: "event_planning") do
        add :mode, :text
      end

      execute """
      UPDATE event_planning.#{table}
      SET mode = CASE WHEN starts_at IS NULL THEN 'call_for_interest' ELSE 'fixed_date' END
      """

      execute "ALTER TABLE event_planning.#{table} ALTER COLUMN mode SET NOT NULL"

      create constraint(table, :mode_is_known,
               prefix: "event_planning",
               check: "mode IN ('fixed_date', 'call_for_interest')"
             )

      create constraint(table, :fixed_date_has_a_schedule,
               prefix: "event_planning",
               check: "mode <> 'fixed_date' OR starts_at IS NOT NULL"
             )
    end
  end

  def down do
    for table <- [:draft_requests, :events] do
      alter table(table, prefix: "event_planning") do
        remove :mode
      end
    end
  end
end
