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

  @impl true
  @spec save(ServerSettings.t()) :: :ok
  def save(%ServerSettings{} = settings) do
    Repo.insert!(%ServerSettingsRecord{
      discord_server_id: settings.discord_server_id.value,
      forum_channel_id: settings.forum_channel.value
    })

    :ok
  end
end
