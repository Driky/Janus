defmodule Server.DiscordIntegration.Infrastructure.EctoServerSettingsRepositoryTest do
  use Server.DataCase, async: true

  alias Server.DiscordIntegration.Domain.ChannelId
  alias Server.DiscordIntegration.Domain.DiscordServerId
  alias Server.DiscordIntegration.Domain.ServerSettings
  alias Server.DiscordIntegration.Infrastructure.EctoServerSettingsRepository
  alias Server.DiscordIntegration.Infrastructure.ServerSettingsRecord

  test "stores a Discord server's settings under its ID" do
    discord_server_id = "18446744073709551615"
    forum_channel_id = "1578694137836732426"
    settings = settings(discord_server_id, forum_channel_id)

    :ok = EctoServerSettingsRepository.save(settings)

    assert %ServerSettingsRecord{forum_channel_id: ^forum_channel_id} =
             Repo.get(ServerSettingsRecord, discord_server_id)
  end

  defp settings(discord_server_id, forum_channel_id) do
    {:ok, discord_server_id} = DiscordServerId.new(discord_server_id)
    {:ok, forum_channel} = ChannelId.new(forum_channel_id)
    ServerSettings.new(discord_server_id, forum_channel)
  end
end
