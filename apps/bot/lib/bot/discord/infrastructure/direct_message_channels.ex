defmodule Bot.Discord.Infrastructure.DirectMessageChannels do
  @moduledoc """
  The direct messages port (`Bot.Discord.Application.DirectMessages`) over
  Discord's REST API, through `Bot.Discord.Infrastructure.DiscordApi`.
  Discord refuses a direct message for a person with a code that is about
  them, and only those are refusals. Any other answer, such as a revoked
  token's, an invalid body's or a code the bot does not know, is a failure,
  which says nothing of the person: taken for a refusal, it would lose
  them the message for good.
  """

  @behaviour Bot.Discord.Application.DirectMessages

  alias Bot.Discord.Infrastructure.ChannelMessages
  alias Bot.Discord.Infrastructure.DiscordRefusal
  alias Nostrum.Error.ApiError

  # Discord's codes about the person: Cannot send messages to this user
  # (they block them, from the Discord server or from the bot), the same
  # for want of a Discord server in common, Unknown User (their account is
  # gone), and Invalid Recipient(s), which can only be them, since a
  # channel is opened for one recipient and nothing else.
  @refused_by_person [50_007, 50_278, 10_013, 50_033]

  @impl true
  def open_channel(user_id) do
    case discord_api().create_dm(String.to_integer(user_id)) do
      {:ok, channel} -> {:ok, Integer.to_string(channel.id)}
      {:error, error} -> {:error, failure(error)}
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
      {:error, error} -> {:error, failure(error)}
    end
  end

  @impl true
  def read_messages_after(channel_id, after_id),
    do: ChannelMessages.read_after(channel_id, after_id)

  defp failure(%ApiError{response: %{code: code}} = error) when code in @refused_by_person,
    do: {:refused, error}

  defp failure(error), do: DiscordRefusal.from_error(error)

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end
