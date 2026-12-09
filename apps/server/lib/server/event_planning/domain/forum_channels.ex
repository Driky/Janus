defmodule Server.EventPlanning.Domain.ForumChannels do
  @moduledoc """
  The port through which Event Planning reads the forum channel of a
  Discord server, the one its events are posted in, when it drafts one
  (none is drafted where there is none) and when it publishes one.
  Discord Integration owns the Discord server's settings, and Event
  Planning never calls another context: the implementation lives outside
  this context, where the two may meet (the web layer's
  `ServerWeb.ForumChannelOfDiscordServer`), and is handed to the use case.
  """

  @doc """
  The forum channel of the Discord server `discord_server_id`, both
  snowflakes as decimal strings, or `:none` when it has none yet (no
  Discord server admin ran `/setup` there).
  """
  @callback forum_channel(discord_server_id :: String.t()) :: {:ok, String.t()} | :none
end
