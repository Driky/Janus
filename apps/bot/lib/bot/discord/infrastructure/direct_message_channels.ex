defmodule Bot.Discord.Infrastructure.DirectMessageChannels do
  @moduledoc """
  The direct messages port (`Bot.Discord.Application.DirectMessages`) over
  Discord's REST API, through `Bot.Discord.Infrastructure.DiscordApi`. A
  4xx Discord answers, but one that only asks to slow down, is its refusal
  for that user: Cannot send messages to this user (50007) for one who
  blocks direct messages, whether from the Discord server or from the bot,
  the same for want of a Discord server in common (50278), or Unknown
  User (10013).
  """

  @behaviour Bot.Discord.Application.DirectMessages

  alias Bot.Discord.Infrastructure.ChannelMessages
  alias Bot.Discord.Infrastructure.DiscordRefusal
  alias Nostrum.Error.ApiError

  # The refusals `DiscordRefusal` names, of the 4xx a direct message
  # channel can be answered with.
  @named_refusals [:missing_access, :missing_permissions, :unknown_channel]

  @impl true
  def open_channel(user_id) do
    case discord_api().create_dm(String.to_integer(user_id)) do
      {:ok, channel} -> {:ok, Integer.to_string(channel.id)}
      {:error, error} -> {:error, failure(DiscordRefusal.from_error(error))}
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
      {:error, error} -> {:error, failure(DiscordRefusal.from_error(error))}
    end
  end

  @impl true
  def read_messages_after(channel_id, after_id) do
    with {:error, reason} <- ChannelMessages.read_after(channel_id, after_id),
         do: {:error, failure(reason)}
  end

  defp failure(reason) when reason in @named_refusals, do: {:refused, reason}

  defp failure(%ApiError{status_code: status} = error) when status in 400..499,
    do: {:refused, error}

  defp failure(reason), do: reason

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end
