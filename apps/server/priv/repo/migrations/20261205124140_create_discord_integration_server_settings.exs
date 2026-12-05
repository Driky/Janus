defmodule Server.Repo.Migrations.CreateDiscordIntegrationServerSettings do
  use Ecto.Migration

  # The Discord Integration context keeps its tables in a Postgres schema of
  # its own, one schema per module (see Architecture in docs/design.md).
  def up do
    execute "CREATE SCHEMA discord_integration"

    # One row per Discord server: its ID, a snowflake held as its decimal
    # string, is the key, so a server never has two settings.
    create table(:server_settings, prefix: "discord_integration", primary_key: false) do
      add :discord_server_id, :text, primary_key: true
      add :forum_channel_id, :text, null: false

      timestamps(type: :utc_datetime_usec)
    end
  end

  def down do
    drop table(:server_settings, prefix: "discord_integration")
    execute "DROP SCHEMA discord_integration"
  end
end
