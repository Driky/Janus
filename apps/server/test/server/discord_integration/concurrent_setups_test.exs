defmodule Server.DiscordIntegration.ConcurrentSetupsTest do
  # Each setup must commit on a connection of its own, as in production, so
  # this test runs outside the SQL sandbox, against real Postgres, and
  # deletes what it stored. Not async: the sandbox mode is global while it
  # runs, and ExUnit runs sync tests after async ones.
  use ExUnit.Case, async: false

  import Ecto.Query

  alias Ecto.Adapters.SQL.Sandbox
  alias Server.DiscordIntegration.Domain.ChannelId
  alias Server.DiscordIntegration.Domain.DiscordServerId
  alias Server.DiscordIntegration.Domain.ServerSettings
  alias Server.DiscordIntegration.Infrastructure.EctoServerSettingsRepository
  alias Server.DiscordIntegration.Infrastructure.ServerSettingsRecord
  alias Server.Repo

  @discord_server_id "1100000000000000099"

  setup do
    Sandbox.mode(Repo, :auto)
    delete_stored()

    on_exit(fn ->
      delete_stored()
      Sandbox.mode(Repo, :manual)
    end)
  end

  # Discord server admins who run the setup command at the same moment, each
  # picking a forum: every save succeeds, and one row holds one of their picks.
  # A guard on the upsert: an insert that read first, or that caught the unique
  # violation, would fail one of them.
  test "setups of the same server at once all succeed and store one row" do
    forum_channel_ids = for n <- 1..20, do: Integer.to_string(1_578_694_137_836_732_400 + n)
    expected_results = List.duplicate(:ok, length(forum_channel_ids))

    {:ok, discord_server_id} = DiscordServerId.new(@discord_server_id)

    results =
      forum_channel_ids
      |> Enum.map(fn forum_channel_id ->
        {:ok, forum_channel} = ChannelId.new(forum_channel_id)
        settings = ServerSettings.new(discord_server_id, forum_channel)
        Task.async(fn -> EctoServerSettingsRepository.save(settings) end)
      end)
      |> Task.await_many()

    [stored_forum_channel_id] =
      Repo.all(
        from record in ServerSettingsRecord,
          where: record.discord_server_id == @discord_server_id,
          select: record.forum_channel_id
      )

    assert {results, stored_forum_channel_id in forum_channel_ids} == {expected_results, true}
  end

  defp delete_stored do
    Repo.delete_all(
      from(record in ServerSettingsRecord, where: record.discord_server_id == @discord_server_id)
    )
  end
end
