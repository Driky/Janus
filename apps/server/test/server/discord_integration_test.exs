defmodule Server.DiscordIntegrationTest do
  use Server.DataCase, async: true

  alias Server.DiscordIntegration

  test "sets a Discord server's forum channel, and replaces it when set again" do
    discord_server_id = "1100000000000000001"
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
end
