defmodule Server.DiscordIntegrationTest do
  use Server.DataCase, async: true

  import Server.SnowflakeFixture

  alias Server.DiscordIntegration

  test "sets a Discord server's forum channel, and replaces it when set again" do
    discord_server_id = unique_snowflake()
    first = %{discord_server_id: discord_server_id, forum_channel_id: "1578694137836732426"}
    second = %{discord_server_id: discord_server_id, forum_channel_id: "1578694137836732427"}
    expected_rows = [{discord_server_id, second.forum_channel_id}]

    {:ok, _first_settings} = DiscordIntegration.set_forum_channel(first)
    {:ok, second_settings} = DiscordIntegration.set_forum_channel(second)

    rows =
      Repo.all(
        from record in "server_settings",
          prefix: "discord_integration",
          select: {record.discord_server_id, record.forum_channel_id}
      )

    assert {second_settings.forum_channel.value, rows} ==
             {second.forum_channel_id, expected_rows}
  end

  # Event Planning reads it, through the web layer, when it publishes an
  # event, and fixes it on the event.
  test "gives the forum channel set for a Discord server" do
    settings = %{
      discord_server_id: unique_snowflake(),
      forum_channel_id: "1578694137836732426"
    }

    {:ok, _settings} = DiscordIntegration.set_forum_channel(settings)

    assert DiscordIntegration.forum_channel(settings.discord_server_id) ==
             {:ok, settings.forum_channel_id}
  end

  # No Discord server admin ran /setup there yet; an ID that is no snowflake
  # names no Discord server that has one.
  for {label, discord_server_id} <- [
        {"that has none", "1100000000000000001"},
        {"whose ID is no snowflake", "01100000000000000001"}
      ] do
    test "gives no forum channel for a Discord server #{label}" do
      assert DiscordIntegration.forum_channel(unquote(discord_server_id)) == :none
    end
  end
end
