defmodule Bot.Discord.Infrastructure.DirectMessageChannels do
  @moduledoc """
  The direct messages port (`Bot.Discord.Application.DirectMessages`) over
  Discord's REST API, through `Bot.Discord.Infrastructure.DiscordApi`.
  """

  @behaviour Bot.Discord.Application.DirectMessages

  alias Bot.Discord.Infrastructure.DiscordRefusal

  @impl true
  def open_channel(user_id) do
    case discord_api().create_dm(String.to_integer(user_id)) do
      {:ok, channel} -> {:ok, Integer.to_string(channel.id)}
      {:error, error} -> {:error, DiscordRefusal.from_error(error)}
    end
  end

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end
