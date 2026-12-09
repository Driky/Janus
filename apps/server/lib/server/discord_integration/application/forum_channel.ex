defmodule Server.DiscordIntegration.Application.ForumChannel do
  @moduledoc """
  Reads the forum channel of a Discord server, the one its events are
  posted in, as a Discord server admin last set it with the bot's setup
  command.
  Event Planning fixes it on an event when the event is published, through
  the web layer, which reads it here: neither context calls the other.
  """

  alias Server.DiscordIntegration.Domain.DiscordServerId

  @doc """
  Runs the use case with `server_settings`, an implementation of
  `Server.DiscordIntegration.Domain.ServerSettingsRepository`. A Discord
  server none was set for, as before any `/setup` there, has none
  (`:none`).
  """
  @spec run(module(), term()) :: {:ok, String.t()} | :none
  def run(server_settings, discord_server_id) do
    with {:ok, discord_server_id} <- DiscordServerId.new(discord_server_id),
         {:ok, settings} <- server_settings.fetch(discord_server_id) do
      {:ok, settings.forum_channel.value}
    else
      # A value that is no Discord server ID names a Discord server that
      # has no settings.
      {:error, _reason} -> :none
    end
  end
end
