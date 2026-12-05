defmodule Server.DiscordIntegration.Domain do
  @moduledoc """
  The Discord Integration context's domain layer: the Server settings
  aggregate and its value objects. It uses nothing outside itself; see
  `Server.Layer`.
  """

  use Server.Layer,
    layer: :domain,
    exports: [ChannelId, DiscordServerId, ServerSettings, ServerSettingsRepository]
end
