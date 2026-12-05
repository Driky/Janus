defmodule Server.DiscordIntegration.Application.SetForumChannel do
  @moduledoc """
  Sets the forum channel of a Discord server: the channel the bot posts
  events in, which a server admin picks with the bot's setup command. The
  bot has locked the forum by then. A server that has a forum channel gets
  the new one in its place.

  Who may do it is not checked here: Discord shows the setup command to
  server admins only, and the role check of the Identity and Access
  context takes that over.
  """

  alias Server.DiscordIntegration.Domain.ChannelId
  alias Server.DiscordIntegration.Domain.DiscordServerId
  alias Server.DiscordIntegration.Domain.ServerSettings

  @type input :: %{discord_server_id: String.t(), forum_channel_id: String.t()}

  @doc """
  Runs the use case with `server_settings`, an implementation of
  `Server.DiscordIntegration.Domain.ServerSettingsRepository`.
  """
  @spec run(module(), input()) :: {:ok, ServerSettings.t()}
  def run(server_settings, %{
        discord_server_id: discord_server_id,
        forum_channel_id: forum_channel_id
      }) do
    {:ok, discord_server_id} = DiscordServerId.new(discord_server_id)
    {:ok, forum_channel} = ChannelId.new(forum_channel_id)
    settings = ServerSettings.new(discord_server_id, forum_channel)
    :ok = server_settings.save(settings)
    {:ok, settings}
  end
end
