defmodule Server.Repo.Migrations.AddDateSetToEventPlanningEvents do
  use Ecto.Migration

  # Whether an organizer set the event's date, fixing a call for interest's
  # tentative date for good: the cards mark a call for interest's date
  # tentative until then, a cancelled one included, which its status
  # alone cannot tell. False for every event stored before it, since none
  # could have its date set. The default keeps the writes of a server
  # older than it, which never sets a date, valid during a rolling deploy.
  # The check holds the domain's rule: only a call for interest with a
  # schedule has its date set. Reverting it drops the column, and with it
  # whether a call for interest's date was set: a server older than it
  # marks such a date tentative again, by its mode alone.
  def change do
    alter table(:events, prefix: "event_planning") do
      add :date_set, :boolean, null: false, default: false
    end

    create constraint(:events, :date_set_only_on_a_dated_call_for_interest,
             prefix: "event_planning",
             check: "NOT date_set OR (mode = 'call_for_interest' AND starts_at IS NOT NULL)"
           )
  end
end
