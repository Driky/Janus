defmodule Server.DiscordIntegration.Infrastructure.EctoServerSettingsRepository do
  @moduledoc """
  `Server.DiscordIntegration.Domain.ServerSettingsRepository` over Postgres,
  in the `discord_integration` schema. It maps the domain's ServerSettings
  to its record, `ServerSettingsRecord`.
  """

  @behaviour Server.DiscordIntegration.Domain.ServerSettingsRepository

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
end
