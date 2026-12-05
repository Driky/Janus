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

  # Setting up a server again replaces its forum channel: one Server
  # settings per Discord server.
  test "replaces a Discord server's stored settings, keeping one row" do
    discord_server_id = "1100000000000000001"
    first_forum_channel_id = "1578694137836732426"
    new_forum_channel_id = "1578694137836732427"
    expected_rows = [{discord_server_id, new_forum_channel_id}]

    :ok = EctoServerSettingsRepository.save(settings(discord_server_id, first_forum_channel_id))
    :ok = EctoServerSettingsRepository.save(settings(discord_server_id, new_forum_channel_id))

    rows =
      Repo.all(
        from record in ServerSettingsRecord,
          where: record.discord_server_id == ^discord_server_id,
          select: {record.discord_server_id, record.forum_channel_id}
      )

    assert rows == expected_rows
  end

  defp settings(discord_server_id, forum_channel_id) do
    {:ok, discord_server_id} = DiscordServerId.new(discord_server_id)
    {:ok, forum_channel} = ChannelId.new(forum_channel_id)
    ServerSettings.new(discord_server_id, forum_channel)
  end
end
