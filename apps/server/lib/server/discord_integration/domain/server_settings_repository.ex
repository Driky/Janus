defmodule Server.DiscordIntegration.Domain.ServerSettingsRepository do
  @moduledoc """
  Where Server settings are kept, one per Discord server. The
  infrastructure layer implements it over Postgres; the use cases reach
  storage only through it.
  """

  alias Server.DiscordIntegration.Domain.ServerSettings

  @doc "Stores a Discord server's settings."
  @callback save(ServerSettings.t()) :: :ok
end
