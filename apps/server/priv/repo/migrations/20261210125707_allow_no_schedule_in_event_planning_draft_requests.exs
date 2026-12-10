defmodule Server.Repo.Migrations.AllowNoScheduleInEventPlanningDraftRequests do
  use Ecto.Migration

  # A request that drafts a call for interest states no schedule: its
  # start's instant, zone and duration are all null, never some of them,
  # as on the events table.
  def up do
    alter table(:draft_requests, prefix: "event_planning") do
      modify :starts_at, :timestamptz, null: true
      modify :time_zone, :text, null: true
      modify :duration_minutes, :integer, null: true
    end

    create constraint(:draft_requests, :schedule_is_whole_or_absent,
             prefix: "event_planning",
             check: """
             (starts_at IS NULL AND time_zone IS NULL AND duration_minutes IS NULL)
             OR (starts_at IS NOT NULL AND time_zone IS NOT NULL AND duration_minutes IS NOT NULL)
             """
           )
  end

  # Only while no request drafted a call for interest: a row with no
  # schedule cannot go back under the NOT NULL constraints.
  def down do
    drop constraint(:draft_requests, :schedule_is_whole_or_absent, prefix: "event_planning")

    alter table(:draft_requests, prefix: "event_planning") do
      modify :starts_at, :timestamptz, null: false
      modify :time_zone, :text, null: false
      modify :duration_minutes, :integer, null: false
    end
  end
end
