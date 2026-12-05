defmodule Bot.Discord.Application.PostStartHereTest do
  use ExUnit.Case, async: true

  import Mox

  alias Bot.Discord.Application.PostStartHere
  alias Bot.Discord.Domain.Forum
  alias Bot.Discord.Domain.ForumLock
  alias Bot.Discord.Domain.ForumTag
  alias Bot.Discord.Domain.StartHere

  setup :verify_on_exit!

  @guild_id "1100000000000000001"
  @forum_id "1578694137836732426"
  @bot_user_id "1578564390074974320"
  @start_here_tag_id "1578694137836731007"
  @post_id "1578694137836750001"

  # PINNED, the channel flag of the forum's pinned post.
  @pinned 2

  # Nothing in the forum yet: the post is created with the Start here tag,
  # which a locked forum requires, then pinned.
  test "creates the Start here post with its tag and pins it, in a forum that has none" do
    expected_calls = [
      {:read, @forum_id},
      {:list_open, @guild_id, @forum_id},
      {:list_closed, @forum_id},
      {:create, @forum_id, StartHere.title(), [@start_here_tag_id], StartHere.message()},
      {:flags, @post_id, @pinned}
    ]

    test_pid = self()

    expect(Bot.ForumsMock, :fetch_forum, fn forum_id ->
      send(test_pid, {:read, forum_id})
      {:ok, locked_forum()}
    end)

    expect(Bot.ForumPostsMock, :list_open_posts, fn guild_id, forum_id ->
      send(test_pid, {:list_open, guild_id, forum_id})
      {:ok, []}
    end)

    expect(Bot.ForumPostsMock, :list_closed_posts, fn forum_id ->
      send(test_pid, {:list_closed, forum_id})
      {:ok, []}
    end)

    expect(Bot.ForumPostsMock, :create_post, fn forum_id, title, tag_ids, message ->
      send(test_pid, {:create, forum_id, title, tag_ids, message})
      {:ok, @post_id}
    end)

    expect(Bot.ForumPostsMock, :set_post_flags, fn post_id, flags ->
      send(test_pid, {:flags, post_id, flags})
      :ok
    end)

    outcome = PostStartHere.run(Bot.ForumsMock, Bot.ForumPostsMock, @forum_id, @bot_user_id)

    assert {outcome, received_in_order(length(expected_calls))} ==
             {{:ok, @post_id}, expected_calls}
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

  # The forum once locked: it requires a tag, and every one is moderated,
  # Start here included, with the ID Discord gave it.
  defp locked_forum do
    %Forum{
      id: @forum_id,
      guild_id: @guild_id,
      permission_overwrites: [],
      available_tags: [
        %ForumTag{
          id: "1578694137836731001",
          name: "Gauging interest",
          moderated: true,
          emoji_id: nil,
          emoji_name: nil
        },
        %ForumTag{
          id: @start_here_tag_id,
          name: "Start here",
          moderated: true,
          emoji_id: nil,
          emoji_name: nil
        }
      ],
      flags: ForumLock.require_tag()
    }
  end
end
