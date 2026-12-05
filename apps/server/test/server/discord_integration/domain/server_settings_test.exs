defmodule Server.DiscordIntegration.Domain.ServerSettingsTest do
  use ExUnit.Case, async: true

  alias Server.DiscordIntegration.Domain.ChannelId
  alias Server.DiscordIntegration.Domain.DiscordServerId
  alias Server.DiscordIntegration.Domain.ServerSettings

  test "holds a Discord server's forum channel" do
    {:ok, discord_server_id} = DiscordServerId.new("1100000000000000001")
    {:ok, forum_channel} = ChannelId.new("1578694137836732426")

    settings = ServerSettings.new(discord_server_id, forum_channel)

    assert {settings.discord_server_id, settings.forum_channel} ==
             {discord_server_id, forum_channel}
  end
end
