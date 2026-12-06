defmodule Server.EventPlanning.ForumChannelsStubs do
  @moduledoc """
  Stand-ins for the port through which Event Planning reads a Discord
  server's forum channel (`Server.EventPlanning.Domain.ForumChannels`),
  for the use case's tests: every Discord server has the forum channel
  `forum_channel_id/0` (`WithForum`), or none (`WithoutForum`).
  """

  # Test support, outside the layers, like the other case templates.
  use Boundary, top_level?: true, check: [in: false, out: false]

  @doc "The forum channel `WithForum` gives every Discord server."
  @spec forum_channel_id() :: String.t()
  def forum_channel_id, do: "1578694137836732426"
end
