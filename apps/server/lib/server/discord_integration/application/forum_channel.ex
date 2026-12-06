defmodule Server.DiscordIntegration.Application.ForumChannel do
  @moduledoc """
  Reads the forum channel of a Discord server, the one its events are
  posted in, as a server admin last set it with the bot's setup command.
  Event Planning fixes it on an event when the event is published, through
  the web layer, which reads it here: neither context calls the other.
  """

  alias Server.DiscordIntegration.Domain.DiscordServerId

  @doc """
  Runs the use case with `server_settings`, an implementation of
  `Server.DiscordIntegration.Domain.ServerSettingsRepository`.
  """
  @spec run(module(), String.t()) :: {:ok, String.t()}
  def run(server_settings, discord_server_id) do
    {:ok, discord_server_id} = DiscordServerId.new(discord_server_id)
    {:ok, settings} = server_settings.fetch(discord_server_id)
    {:ok, settings.forum_channel.value}
  end
end
