defmodule Server.DiscordIntegration.Application do
  @moduledoc """
  The Discord Integration context's application layer: its use cases. It
  may use the domain layer only; see `Server.Layer`.
  """

  use Server.Layer, layer: :application, exports: [ForumChannel, SetForumChannel]
end
