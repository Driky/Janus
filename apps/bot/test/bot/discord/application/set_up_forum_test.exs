defmodule Bot.Discord.Application.SetUpForumTest do
  use ExUnit.Case, async: true

  import Mox

  alias Bot.Discord.Application.SetUpForum
  alias Bot.Discord.Domain.Forum
  alias Bot.Discord.Domain.ForumLock

  setup :verify_on_exit!

  @guild_id "1100000000000000001"
  @forum_id "1578694137836732426"

  @bot_user_id "1578564390074974320"

  # Discord's channel types for a text channel and a forum.
  @text_channel 0
  @forum_channel 15

  # Neither mock expects a call, so touching Discord or the server fails
  # the test. Discord offers only forums in the option, but an older client
  # or a crafted request can send another channel.
  test "refuses a picked channel that is not a forum, touching nothing" do
    request = %{guild_id: @guild_id, channel_id: @forum_id, channel_type: @text_channel}

    assert SetUpForum.run(Bot.ForumsMock, Bot.ServerMock, request) == {:not_a_forum, @forum_id}
  end

  # The server saves the forum only once it is locked, so the bot never
  # posts in a forum that members can post in too. The flag comes after
  # the tags: the spike saw Discord need them first.
  test "locks the forum, then saves it as the server's forum channel" do
    request = %{guild_id: @guild_id, channel_id: @forum_id, channel_type: @forum_channel}
    forum = forum()
    {:ok, expected_tags} = ForumLock.tags(forum)

    expected_calls = [
      {:overwrite, ForumLock.everyone_overwrite(forum)},
      {:overwrite, ForumLock.bot_overwrite(forum, @bot_user_id)},
      {:tags, expected_tags},
      {:flags, ForumLock.flags(forum)},
      {:saved, @guild_id, @forum_id}
    ]

    test_pid = self()
    expect(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum} end)
    expect(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)

    expect(Bot.ForumsMock, :put_overwrite, 2, fn @forum_id, overwrite ->
      send(test_pid, {:overwrite, overwrite})
      :ok
    end)

    expect(Bot.ForumsMock, :set_tags, fn @forum_id, tags ->
      send(test_pid, {:tags, tags})
      :ok
    end)

    expect(Bot.ForumsMock, :set_flags, fn @forum_id, flags ->
      send(test_pid, {:flags, flags})
      :ok
    end)

    expect(Bot.ServerMock, :set_forum_channel, fn guild_id, forum_id ->
      send(test_pid, {:saved, guild_id, forum_id})
      :ok
    end)

    outcome = SetUpForum.run(Bot.ForumsMock, Bot.ServerMock, request)

    assert {outcome, received_in_order(length(expected_calls))} ==
             {{:locked, @forum_id}, expected_calls}
  end

  # No write is expected, so changing the forum or saving it fails the
  # test: a forum the bot cannot fully lock is left as it was.
  test "refuses a forum whose tags would exceed Discord's limit, changing nothing" do
    request = %{guild_id: @guild_id, channel_id: @forum_id, channel_type: @forum_channel}
    forum = %Forum{forum() | available_tags: admin_tags(14)}
    {:error, {:too_many_tags, expected_count}} = ForumLock.tags(forum)

    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum} end)
    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)

    assert SetUpForum.run(Bot.ForumsMock, Bot.ServerMock, request) ==
             {:too_many_tags, @forum_id, expected_count}
  end

  # The messages already in the test process's mailbox, oldest first.
  defp received_in_order(count) do
    for _message <- 1..count//1 do
      receive do
        message -> message
      after
        0 -> :nothing
      end
    end
  end

  defp admin_tags(count) do
    for n <- 1..count,
        do: %Bot.Discord.Domain.ForumTag{
          id: Integer.to_string(1_578_694_137_836_730_000 + n),
          name: "Topic #{n}",
          moderated: false,
          emoji_id: nil,
          emoji_name: nil
        }
  end

  defp forum do
    %Forum{
      id: @forum_id,
      guild_id: @guild_id,
      permission_overwrites: [],
      available_tags: [],
      flags: 0
    }
  end
end
