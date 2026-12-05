defmodule Server.DiscordIntegration.Infrastructure do
  @moduledoc """
  The Discord Integration context's infrastructure layer: the repository
  over Postgres. It may use the domain and application layers and the
  context's deps; see `Server.Layer`.
  """

  use Server.Layer, layer: :infrastructure, exports: [EctoServerSettingsRepository]
end
