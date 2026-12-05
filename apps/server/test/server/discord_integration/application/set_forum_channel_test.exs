defmodule Server.DiscordIntegration.Application.SetForumChannelTest do
  use ExUnit.Case, async: true

  import Mox

  alias Server.DiscordIntegration.Application.SetForumChannel
  alias Server.DiscordIntegration.Domain.ChannelId
  alias Server.DiscordIntegration.Domain.DiscordServerId
  alias Server.DiscordIntegration.Domain.ServerSettings
  alias Server.DiscordIntegration.ServerSettingsRepositoryMock

  setup :verify_on_exit!

  test "saves the Discord server's settings with the forum channel and returns them" do
    discord_server_id = "1100000000000000001"
    forum_channel_id = "1578694137836732426"
    {:ok, expected_server_id} = DiscordServerId.new(discord_server_id)
    {:ok, expected_forum_channel} = ChannelId.new(forum_channel_id)
    expected = ServerSettings.new(expected_server_id, expected_forum_channel)

    expect(ServerSettingsRepositoryMock, :save, fn ^expected -> :ok end)

    result =
      SetForumChannel.run(ServerSettingsRepositoryMock, %{
        discord_server_id: discord_server_id,
        forum_channel_id: forum_channel_id
      })

    assert result == {:ok, expected}
  end

  # The repository mock expects nothing, so a save fails the test.
  for {field, input} <- [
        {:discord_server_id,
         %{discord_server_id: "0123", forum_channel_id: "1578694137836732426"}},
        {:forum_channel_id,
         %{discord_server_id: "1100000000000000001", forum_channel_id: "not a channel"}}
      ] do
    test "refuses a #{field} that is not a snowflake, naming the field, and saves nothing" do
      input = unquote(Macro.escape(input))
      expected_field = unquote(field)

      assert {:error, {:invalid, ^expected_field, _message}} =
               SetForumChannel.run(ServerSettingsRepositoryMock, input)
    end
  end
end
