defmodule Server.Repo.Migrations.AddDiscordServerIndexToEventPlanningEvents do
  use Ecto.Migration

  # A Discord server's events by their ID, a UUIDv7, which orders them by
  # when they were drafted: finding events by name reads them newest
  # drafted first, backward along it, and stops at its limit rather than
  # sort every event of the Discord server first. The title's match, a
  # substring in any case, no B-tree serves, so the read filters the
  # index's rows by it.
  def change do
    create index(:events, [:discord_server_id, :id],
             prefix: "event_planning",
             name: :events_by_discord_server_index
           )
  end
end
