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

    # The domain's rule (Server.DiscordIntegration.Domain.Snowflake): digits
    # only, no leading zero, at most 2^64 - 1. The CASE runs the cast only on
    # a string of digits, since Postgres does not promise to evaluate an AND
    # from left to right.
    create constraint(:server_settings, :discord_server_id_is_a_snowflake,
             prefix: "discord_integration",
             check: snowflake_check("discord_server_id")
           )

    create constraint(:server_settings, :forum_channel_id_is_a_snowflake,
             prefix: "discord_integration",
             check: snowflake_check("forum_channel_id")
           )
  end

  def down do
    drop table(:server_settings, prefix: "discord_integration")
    execute "DROP SCHEMA discord_integration"
  end

  defp snowflake_check(column) do
    """
    CASE WHEN #{column} ~ '^[1-9][0-9]{0,19}$'
      THEN #{column}::numeric <= 18446744073709551615
      ELSE false
    END
    """
  end
end
