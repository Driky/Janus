defmodule Server.Repo.Migrations.AddModeToEventPlanningEvents do
  use Ecto.Migration

  # How an event starts, chosen when it is drafted: fixed_date, or
  # call_for_interest, which may carry a tentative date or none. A fixed
  # date always has a schedule.
  def up do
    alter table(:events, prefix: "event_planning") do
      add :mode, :text, null: false
    end

    create constraint(:events, :mode_is_known,
             prefix: "event_planning",
             check: "mode IN ('fixed_date', 'call_for_interest')"
           )

    create constraint(:events, :fixed_date_has_a_schedule,
             prefix: "event_planning",
             check: "mode <> 'fixed_date' OR starts_at IS NOT NULL"
           )
  end

  def down do
    alter table(:events, prefix: "event_planning") do
      remove :mode
    end
  end
end
