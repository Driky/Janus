defmodule Server.EventPlanning.ForumChannelsStubs.WithForum do
  @moduledoc "Every Discord server has the forum channel `ForumChannelsStubs.forum_channel_id/0`."

  use Boundary, top_level?: true, check: [in: false, out: false]

  @behaviour Server.EventPlanning.Domain.ForumChannels

  alias Server.EventPlanning.ForumChannelsStubs

  @impl true
  def forum_channel(_discord_server_id), do: {:ok, ForumChannelsStubs.forum_channel_id()}
end
