defmodule Bot.Discord.Infrastructure.DirectMessageChannelsTest do
  use ExUnit.Case, async: true

  import Mox

  alias Bot.Discord.Domain.PostMessage
  alias Bot.Discord.Infrastructure.DirectMessageChannels
  alias Bot.Discord.Infrastructure.DiscordRefusal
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

  # Discord's answer about this very person, which no retry gets past.
  for {label, status_code, code, message} <- [
        {"who blocks the bot's direct messages", 403, 50_007,
         "Cannot send messages to this user"},
        {"who shares no Discord server with the bot", 403, 50_278,
         "Cannot send messages to this user due to having no mutual guilds"},
        {"whose account is gone", 404, 10_013, "Unknown User"},
        {"who cannot be sent direct messages at all", 400, 50_033, "Invalid Recipient(s)"}
      ] do
    test "says Discord refuses a user #{label}, opening the channel or sending the notice" do
      error = %ApiError{
        status_code: unquote(status_code),
        response: %{code: unquote(code), message: unquote(message)}
      }

      stub_refused(error)

      assert {DirectMessageChannels.open_channel(@user_id),
              DirectMessageChannels.send_notice(@channel_id, @notice)} ==
               {{:error, {:refused, error}}, {:error, {:refused, error}}}
    end
  end

  # Nothing here says the person takes no direct message: the bot's token
  # was revoked, its request is wrong, or Discord refuses for a reason the
  # bot does not know. Taken for a refusal, the notice would be lost for
  # good.
  for {label, status_code, code, message} <- [
        {"a revoked token", 401, 0, "401: Unauthorized"},
        {"an invalid body", 400, 50_035, "Invalid Form Body"},
        {"a 403 it does not know", 403, 20_026, "Your bot has been flagged"},
        {"a channel it cannot see", 403, 50_001, "Missing Access"}
      ] do
    test "says the call failed, not that the user refuses, for #{label}" do
      error = %ApiError{
        status_code: unquote(status_code),
        response: %{code: unquote(code), message: unquote(message)}
      }

      stub_refused(error)
      failed = {:error, DiscordRefusal.from_error(error)}

      assert {DirectMessageChannels.open_channel(@user_id),
              DirectMessageChannels.send_notice(@channel_id, @notice)} == {failed, failed}
    end
  end

  for {label, error} <- [
        {"a 429",
         %ApiError{status_code: 429, response: %{message: "You are being rate limited."}}},
        {"direct messages opened too fast",
         %ApiError{
           status_code: 400,
           response: %{code: 40_003, message: "You are opening direct messages too fast"}
         }},
        {"a 5xx", %ApiError{status_code: 503, response: "Service Unavailable"}}
      ] do
    test "says Discord is unavailable for a moment for #{label}" do
      error = unquote(Macro.escape(error))
      stub_refused(error)
      unavailable = {:error, {:discord_unavailable, error}}

      assert {DirectMessageChannels.open_channel(@user_id),
              DirectMessageChannels.send_notice(@channel_id, @notice)} ==
               {unavailable, unavailable}
    end
  end

  # What the bot sent cannot be told then, whatever Discord's code says:
  # reading its own channel is nothing the user can refuse.
  test "never says the user refuses when the channel's messages cannot be read" do
    error = %ApiError{
      status_code: 403,
      response: %{code: 50_007, message: "Cannot send messages to this user"}
    }

    stub(Bot.DiscordApiMock, :bot_user_id, fn -> @bot_user_id end)

    stub(Bot.DiscordApiMock, :list_messages_after, fn _channel_id, _after_id, _limit ->
      {:error, error}
    end)

    assert DirectMessageChannels.read_messages_after(@channel_id, "1") == {:error, error}
  end

  # Discord answers `error` to the calls made for the user.
  defp stub_refused(error) do
    stub(Bot.DiscordApiMock, :create_dm, fn _user_id -> {:error, error} end)
    stub(Bot.DiscordApiMock, :create_message, fn _channel_id, _message -> {:error, error} end)
  end
end
