defmodule Server.EventPlanning.ForumChannelsStubs.WithoutForum do
  @moduledoc "No Discord server has a forum channel: no Discord server admin ran `/setup`."

  use Boundary, top_level?: true, check: [in: false, out: false]

  @behaviour Server.EventPlanning.Domain.ForumChannels

  @impl true
  def forum_channel(_discord_server_id), do: :none
end
