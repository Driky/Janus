defmodule Bot.Discord.Infrastructure.DirectMessageChannelsTest do
  use ExUnit.Case, async: true

  import Mox

  alias Bot.Discord.Domain.PostMessage
  alias Bot.Discord.Infrastructure.DirectMessageChannels
  alias Nostrum.Error.ApiError
  alias Nostrum.Struct.Channel
  alias Nostrum.Struct.Embed
  alias Nostrum.Struct.Message
  alias Nostrum.Struct.User

  setup :set_mox_private
  setup :verify_on_exit!

  @user_id "80351110224678913"
  @channel_id "1578694137836790001"
  @bot_user_id 1_578_564_390_074_974_320

  @notice %{
    content: "The date poll of **Picnic by the lake** closed at its deadline.",
    embed: %{
      title: "Picnic by the lake",
      description: "Nobody is available on any of the date options.",
      fields: [%{name: "Duration", value: "3 hours"}],
      footer: "Poll-closed notice 0193f1a2-7b3c-7def-8123-000000000003"
    }
  }

  # POST /users/@me/channels answers the channel there is, or a new one.
  test "open_channel gives the ID of the direct message channel with the user" do
    expect(Bot.DiscordApiMock, :create_dm, fn 80_351_110_224_678_913 ->
      {:ok, %Channel{id: 1_578_694_137_836_790_001, type: 1}}
    end)

    assert DirectMessageChannels.open_channel(@user_id) == {:ok, @channel_id}
  end

  test "send_notice sends the notice's text and embed in the channel, resolving no mention" do
    expected = %{
      content: @notice.content,
      embeds: [
        %{
          title: @notice.embed.title,
          description: @notice.embed.description,
          fields: @notice.embed.fields,
          footer: %{text: @notice.embed.footer}
        }
      ],
      allowed_mentions: :none
    }

    expect(Bot.DiscordApiMock, :create_message, fn 1_578_694_137_836_790_001, ^expected ->
      {:ok, %Message{}}
    end)

    assert DirectMessageChannels.send_notice(@channel_id, @notice) == :ok
  end

  # A run that resumes a stopped one looks there for the notice it sent.
  test "read_messages_after reads a page of the channel's messages, telling the bot's own apart" do
    after_id = "1578694137836760000"

    stub(Bot.DiscordApiMock, :bot_user_id, fn -> @bot_user_id end)

    expect(Bot.DiscordApiMock, :list_messages_after, fn
      1_578_694_137_836_790_001, 1_578_694_137_836_760_000, 100 ->
        {:ok,
         [
           %Message{
             id: 1_578_694_137_836_760_001,
             author: %User{id: @bot_user_id},
             content: @notice.content,
             embeds: [%Embed{footer: %Embed.Footer{text: @notice.embed.footer}}]
           }
         ]}
    end)

    expected = [
      %PostMessage{
        id: "1578694137836760001",
        own?: true,
        content: @notice.content,
        footer: @notice.embed.footer
      }
    ]

    assert DirectMessageChannels.read_messages_after(@channel_id, after_id) == {:ok, expected}
  end
end
