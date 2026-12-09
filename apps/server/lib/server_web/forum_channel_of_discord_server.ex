defmodule ServerWeb.ForumChannelOfDiscordServer do
  @moduledoc """
  The port Event Planning reads a Discord server's forum channel through
  when it drafts or publishes an event (`Server.EventPlanning.Domain.ForumChannels`),
  over Discord Integration, which keeps each Discord server's settings.

  Neither context may call the other, and the web layer is where the two
  meet, as it already orchestrates them for each request (and the
  composition root, `Server.Application`, wires processes, not requests):
  `ServerWeb` may call every context's public API, so the adapter lives
  here, and the event controller hands it to `Server.EventPlanning`.
  """

  @behaviour Server.EventPlanning.Domain.ForumChannels

  @impl true
  def forum_channel(discord_server_id),
    do: Server.DiscordIntegration.forum_channel(discord_server_id)
end
