defmodule Server.DiscordIntegration.Domain.ServerSettings do
  @moduledoc """
  The Server settings aggregate: how one Discord server is set up for the
  bot, one per Discord server, which its ID identifies. So far it holds the
  forum channel the bot posts events in. The optional notice channel, the
  defaults for new events and the Discord server admins join it with the
  stories that use them.

  Setting the forum channel of a server that has one replaces it: the
  repository keeps one Server settings per Discord server.
  """

  alias Server.DiscordIntegration.Domain.ChannelId
  alias Server.DiscordIntegration.Domain.DiscordServerId

  @enforce_keys [:discord_server_id, :forum_channel]
  defstruct [:discord_server_id, :forum_channel]

  @type t :: %__MODULE__{discord_server_id: DiscordServerId.t(), forum_channel: ChannelId.t()}

  @doc "The settings of a Discord server whose forum channel is `forum_channel`."
  @spec new(DiscordServerId.t(), ChannelId.t()) :: t()
  def new(%DiscordServerId{} = discord_server_id, %ChannelId{} = forum_channel),
    do: %__MODULE__{discord_server_id: discord_server_id, forum_channel: forum_channel}
end
