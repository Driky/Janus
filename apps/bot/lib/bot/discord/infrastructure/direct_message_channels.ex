defmodule Bot.Discord.Infrastructure.DirectMessageChannels do
  @moduledoc """
  The direct messages port (`Bot.Discord.Application.DirectMessages`) over
  Discord's REST API, through `Bot.Discord.Infrastructure.DiscordApi`.
  """

  @behaviour Bot.Discord.Application.DirectMessages

  alias Bot.Discord.Infrastructure.ChannelMessages
  alias Bot.Discord.Infrastructure.DiscordRefusal

  @impl true
  def open_channel(user_id) do
    case discord_api().create_dm(String.to_integer(user_id)) do
      {:ok, channel} -> {:ok, Integer.to_string(channel.id)}
      {:error, error} -> {:error, DiscordRefusal.from_error(error)}
    end
  end

  # The title an organizer wrote could hold a mention, which must notify
  # nobody: Nostrum's `:none` is Discord's `parse: []`.
  @impl true
  def send_notice(channel_id, notice) do
    message = %{
      content: notice.content,
      embeds: [
        %{
          title: notice.embed.title,
          description: notice.embed.description,
          fields: notice.embed.fields,
          footer: %{text: notice.embed.footer}
        }
      ],
      allowed_mentions: :none
    }

    case discord_api().create_message(String.to_integer(channel_id), message) do
      {:ok, _message} -> :ok
      {:error, error} -> {:error, DiscordRefusal.from_error(error)}
    end
  end

  @impl true
  def read_messages_after(channel_id, after_id),
    do: ChannelMessages.read_after(channel_id, after_id)

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end
