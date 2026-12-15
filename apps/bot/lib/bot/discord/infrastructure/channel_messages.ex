defmodule Bot.Discord.Infrastructure.ChannelMessages do
  @moduledoc """
  Reads the messages of a Discord channel the bot writes in, through
  `Bot.Discord.Infrastructure.DiscordApi`, as
  `Bot.Discord.Domain.PostMessage`s, for every port whose use case looks
  there for what the bot posted: the forum posts port
  (`Bot.Discord.Infrastructure.ForumThreads`) and the direct messages port
  (`Bot.Discord.Infrastructure.DirectMessageChannels`).
  """

  alias Bot.Discord.Domain.ForumSetup
  alias Bot.Discord.Domain.PostMessage
  alias Bot.Discord.Infrastructure.DiscordRefusal
  alias Nostrum.Struct.Embed
  alias Nostrum.Struct.Message

  # The most messages Discord gives in one page.
  @page 100

  @doc """
  A page of the messages of the channel `channel_id` posted after the
  message `after_id`: the at most 100 posted right after it, in no
  particular order, each telling whether the bot itself posted it: its
  author is the bot's user. The caller decides whether to read on. Before
  Discord's READY no message can be told the bot's own, and none is read
  (`:bot_user_unknown`).
  """
  @spec read_after(String.t(), String.t()) ::
          {:ok, [PostMessage.t()]} | {:error, ForumSetup.refusal() | :bot_user_unknown}
  def read_after(channel_id, after_id) do
    case discord_api().bot_user_id() do
      nil ->
        {:error, :bot_user_unknown}

      bot_user_id ->
        channel_id
        |> String.to_integer()
        |> discord_api().list_messages_after(String.to_integer(after_id), @page)
        |> case do
          {:ok, messages} -> {:ok, Enum.map(messages, &to_post_message(&1, bot_user_id))}
          {:error, error} -> {:error, DiscordRefusal.from_error(error)}
        end
    end
  end

  defp to_post_message(%Message{} = message, bot_user_id) do
    %PostMessage{
      id: Integer.to_string(message.id),
      own?: message.author != nil and message.author.id == bot_user_id,
      content: message.content || "",
      footer: footer(message)
    }
  end

  @doc "The text of the footer of the first embed of `message`, nil for a message with none."
  @spec footer(Message.t()) :: String.t() | nil
  def footer(%Message{embeds: [%Embed{footer: %Embed.Footer{text: text}} | _more]}), do: text
  def footer(%Message{}), do: nil

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end
