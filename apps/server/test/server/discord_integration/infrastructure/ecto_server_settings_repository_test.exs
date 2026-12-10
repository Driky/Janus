defmodule Server.DiscordIntegration.Infrastructure.EctoServerSettingsRepositoryTest do
  use Server.DataCase, async: true

  import Server.SnowflakeFixture

  alias Server.DiscordIntegration.Domain.ChannelId
  alias Server.DiscordIntegration.Domain.DiscordServerId
  alias Server.DiscordIntegration.Domain.ServerSettings
  alias Server.DiscordIntegration.Infrastructure.EctoServerSettingsRepository
  alias Server.DiscordIntegration.Infrastructure.ServerSettingsRecord

  # The largest Discord server ID, which no other test module writes.
  test "stores a Discord server's settings under its ID" do
    discord_server_id = "18446744073709551615"
    forum_channel_id = "1578694137836732426"
    settings = settings(discord_server_id, forum_channel_id)

    :ok = EctoServerSettingsRepository.save(settings)

    assert %ServerSettingsRecord{forum_channel_id: ^forum_channel_id} =
             Repo.get(ServerSettingsRecord, discord_server_id)
  end

  test "fetches settings equal to those it saved, and none for a Discord server it has none of" do
    settings = settings(unique_snowflake(), "1578694137836732426")
    {:ok, other_discord_server_id} = DiscordServerId.new("1100000000000000002")
    :ok = EctoServerSettingsRepository.save(settings)

    assert {EctoServerSettingsRepository.fetch(settings.discord_server_id),
            EctoServerSettingsRepository.fetch(other_discord_server_id)} ==
             {{:ok, settings}, {:error, :not_found}}
  end

  # Setting up a server again replaces its forum channel: one Server
  # settings per Discord server.
  test "replaces a Discord server's stored settings, keeping one row" do
    discord_server_id = unique_snowflake()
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

  # The database holds the domain's rule too, so no other writer can store
  # an ID the domain would refuse, in either column.
  for column <- [:discord_server_id, :forum_channel_id],
      {label, id} <- [
        {"a leading zero", "080351110224678912"},
        {"zero", "0"},
        {"more than 64 bits", "18446744073709551616"},
        {"a letter", "80351110224678912a"},
        {"a sign", "-80351110224678912"},
        {"nothing", ""}
      ] do
    test "the database refuses a #{column} with #{label}" do
      valid_id = "1100000000000000001"
      now = DateTime.utc_now()

      row =
        Map.put(
          %{
            discord_server_id: valid_id,
            forum_channel_id: valid_id,
            inserted_at: now,
            updated_at: now
          },
          unquote(column),
          unquote(id)
        )

      error = assert_raise Postgrex.Error, fn -> Repo.insert_all(ServerSettingsRecord, [row]) end

      assert error.postgres.code == :check_violation
    end
  end

  defp settings(discord_server_id, forum_channel_id) do
    {:ok, discord_server_id} = DiscordServerId.new(discord_server_id)
    {:ok, forum_channel} = ChannelId.new(forum_channel_id)
    ServerSettings.new(discord_server_id, forum_channel)
  end
end
