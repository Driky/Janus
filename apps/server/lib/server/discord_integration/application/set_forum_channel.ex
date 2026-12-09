defmodule Server.DiscordIntegration.Application.SetForumChannel do
  @moduledoc """
  Sets the forum channel of a Discord server: the channel the bot posts
  events in, which a Discord server admin picks with the bot's setup
  command. The bot has locked the forum by then. A Discord server that has
  a forum channel gets the new one in its place.

  Who may do it is not checked here, and this context does not ask the
  Identity and Access context: the web layer resolves who acts and asks
  its role check whether they are Discord server admin of the Discord
  server before it calls this use case. Discord shows the setup command by
  default to members with Administrator only, but that is a default a
  Discord server admin can widen, not a guarantee.
  """

  alias Server.DiscordIntegration.Domain.ChannelId
  alias Server.DiscordIntegration.Domain.DiscordServerId
  alias Server.DiscordIntegration.Domain.ServerSettings

  @type input :: %{discord_server_id: String.t(), forum_channel_id: String.t()}

  @typedoc "Which field of the input broke a rule, and the rule."
  @type error :: {:invalid, :discord_server_id | :forum_channel_id, message :: String.t()}

  @doc """
  Runs the use case with `server_settings`, an implementation of
  `Server.DiscordIntegration.Domain.ServerSettingsRepository`.
  """
  @spec run(module(), input()) :: {:ok, ServerSettings.t()} | {:error, error()}
  def run(server_settings, %{
        discord_server_id: discord_server_id,
        forum_channel_id: forum_channel_id
      }) do
    with {:ok, discord_server_id} <-
           valid(:discord_server_id, DiscordServerId.new(discord_server_id)),
         {:ok, forum_channel} <- valid(:forum_channel_id, ChannelId.new(forum_channel_id)) do
      settings = ServerSettings.new(discord_server_id, forum_channel)
      :ok = server_settings.save(settings)
      {:ok, settings}
    end
  end

  defp valid(_field, {:ok, value}), do: {:ok, value}
  defp valid(field, {:error, {:invalid, message}}), do: {:error, {:invalid, field, message}}
end
