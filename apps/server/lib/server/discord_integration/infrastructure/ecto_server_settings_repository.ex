defmodule Server.DiscordIntegration.Infrastructure.EctoServerSettingsRepository do
  @moduledoc """
  `Server.DiscordIntegration.Domain.ServerSettingsRepository` over Postgres,
  in the `discord_integration` schema. It maps the domain's ServerSettings
  to its record, `ServerSettingsRecord`.
  """

  @behaviour Server.DiscordIntegration.Domain.ServerSettingsRepository

  alias Server.DiscordIntegration.Domain.ChannelId
  alias Server.DiscordIntegration.Domain.DiscordServerId
  alias Server.DiscordIntegration.Domain.ServerSettings
  alias Server.DiscordIntegration.Infrastructure.ServerSettingsRecord
  alias Server.Repo

  # One statement, INSERT ... ON CONFLICT DO UPDATE on the Discord server
  # ID, the key: a server's settings are stored once, and saving them again
  # replaces them. Postgres runs it atomically, so two setups of the same
  # server at once never store two rows and neither fails: the one that
  # commits last wins. The first insert's time stays.
  @impl true
  @spec save(ServerSettings.t()) :: :ok
  def save(%ServerSettings{} = settings) do
    now = DateTime.utc_now()

    Repo.insert!(
      %ServerSettingsRecord{
        discord_server_id: settings.discord_server_id.value,
        forum_channel_id: settings.forum_channel.value,
        inserted_at: now,
        updated_at: now
      },
      on_conflict: [set: [forum_channel_id: settings.forum_channel.value, updated_at: now]],
      conflict_target: [:discord_server_id]
    )

    :ok
  end

  # Stored values passed the domain's rules when they were written, so they
  # are trusted here.
  @impl true
  @spec fetch(DiscordServerId.t()) :: {:ok, ServerSettings.t()} | {:error, :not_found}
  def fetch(%DiscordServerId{value: discord_server_id} = id) do
    case Repo.get(ServerSettingsRecord, discord_server_id) do
      nil ->
        {:error, :not_found}

      record ->
        {:ok, forum_channel} = ChannelId.new(record.forum_channel_id)
        {:ok, ServerSettings.new(id, forum_channel)}
    end
  end
end
