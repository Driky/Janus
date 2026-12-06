defmodule Server.DiscordIntegration do
  @moduledoc """
  The Discord Integration bounded context, on the server's side: what the
  bot needs remembered about each Discord server, since the bot holds no
  state of its own. Its Server settings aggregate says, for each Discord
  server, which forum channel the bot posts events in.

  This module is the context's public API, the one the web layer calls. Its
  layers are the sub-boundaries `Server.DiscordIntegration.Domain`,
  `Server.DiscordIntegration.Application` and
  `Server.DiscordIntegration.Infrastructure` (see `Server.Layer`). Its
  tables live in the Postgres schema `discord_integration`.
  """

  # Interface code may use domain types, never the layers' modules that act
  # on them. The web layer reads the ServerSettings this API returns, made
  # up of Domain.ServerSettings, Domain.DiscordServerId and
  # Domain.ChannelId, and checks a request's IDs with the latter two's
  # pattern/0, refusing them with their rule/0.
  use Boundary,
    deps: [Server.Repo],
    exports: [Domain.ChannelId, Domain.DiscordServerId, Domain.ServerSettings]

  alias Server.DiscordIntegration.Application.ForumChannel
  alias Server.DiscordIntegration.Application.SetForumChannel
  alias Server.DiscordIntegration.Infrastructure.EctoServerSettingsRepository

  @doc """
  Sets the forum channel of a Discord server, replacing the one it had; see
  `Server.DiscordIntegration.Application.SetForumChannel`.
  """
  @spec set_forum_channel(SetForumChannel.input()) ::
          {:ok, Server.DiscordIntegration.Domain.ServerSettings.t()}
          | {:error, SetForumChannel.error()}
  def set_forum_channel(input), do: SetForumChannel.run(EctoServerSettingsRepository, input)

  @doc """
  The forum channel of the Discord server `discord_server_id`, both
  snowflakes as decimal strings, or `:none` when none was set; see
  `Server.DiscordIntegration.Application.ForumChannel`.
  """
  @spec forum_channel(String.t()) :: {:ok, String.t()} | :none
  def forum_channel(discord_server_id),
    do: ForumChannel.run(EctoServerSettingsRepository, discord_server_id)
end
