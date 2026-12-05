defmodule Server.DiscordIntegration.Infrastructure.ServerSettingsRecord do
  @moduledoc """
  A Discord server's settings as stored in
  `discord_integration.server_settings`, keyed by the Discord server ID.
  Not the domain's ServerSettings:
  `Server.DiscordIntegration.Infrastructure.EctoServerSettingsRepository`
  maps between them.
  """

  use Ecto.Schema

  @schema_prefix "discord_integration"
  @primary_key {:discord_server_id, :string, autogenerate: false}
  @timestamps_opts [type: :utc_datetime_usec]

  schema "server_settings" do
    field :forum_channel_id, :string

    timestamps()
  end
end
