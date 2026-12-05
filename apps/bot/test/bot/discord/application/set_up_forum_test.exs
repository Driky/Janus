defmodule Bot.Discord.Application.SetUpForumTest do
  use ExUnit.Case, async: true

  import Mox

  alias Bot.Discord.Application.SetUpForum
  alias Bot.Discord.Domain.DiscordMember
  alias Bot.Discord.Domain.Forum
  alias Bot.Discord.Domain.ForumLock
  alias Bot.Discord.Domain.ForumTag

  setup :verify_on_exit!

  @guild_id "1100000000000000001"
  @forum_id "1578694137836732426"

  # The member who runs /setup: a server admin of the Discord server.
  @member %DiscordMember{
    user_id: "80351110224678912",
    display_name: "Ada",
    server_id: @guild_id,
    server_admin?: true
  }

  @bot_user_id "1578564390074974320"
  @start_here_tag_id "1578694137836731007"
  @post_id "1578694137836750001"

  # Discord's channel types for a text channel and a forum.
  @text_channel 0
  @forum_channel 15

  # Discord shows /setup by default to members with Administrator, a
  # default a server admin can widen, so the bot checks the member's admin
  # rights itself before any write. Neither mock expects a call, so
  # touching Discord or the server fails the test.
  test "refuses a member who is no server admin, touching nothing" do
    member = %DiscordMember{@member | server_admin?: false}
    request = %{member: member, channel_id: @forum_id, channel_type: @forum_channel}

    assert SetUpForum.run(Bot.ForumsMock, Bot.ForumPostsMock, Bot.ServerMock, request) ==
             {:not_server_admin, @forum_id}
  end

  # Neither mock expects a call, so touching Discord or the server fails
  # the test. Discord offers only forums in the option, but an older client
  # or a crafted request can send another channel.
  test "refuses a picked channel that is not a forum, touching nothing" do
    request = %{member: @member, channel_id: @forum_id, channel_type: @text_channel}

    assert SetUpForum.run(Bot.ForumsMock, Bot.ForumPostsMock, Bot.ServerMock, request) ==
             {:not_a_forum, @forum_id}
  end

  # The server saves the forum only once it is locked, so the bot never
  # posts in a forum that members can post in too. The bot's overwrite
  # comes before the @everyone deny, so a failure in between never leaves
  # the bot unable to post. Discord refuses Require
  # tag while every tag is moderated, so the tags go first with Start here
  # open, then the flag, then the tags again, read back with the IDs
  # Discord gave them, every one moderated.
  test "locks a forum that requires no tag yet, then saves it as the server's forum channel" do
    request = %{member: @member, channel_id: @forum_id, channel_type: @forum_channel}
    forum = forum()
    {:ok, {:require_tag, opening_tags, expected_flags}} = ForumLock.tag_lock(forum)
    tagged_forum = %Forum{forum | available_tags: created(opening_tags), flags: expected_flags}
    {:ok, expected_tags} = ForumLock.tags(tagged_forum)

    expected_calls = [
      {:overwrite, ForumLock.bot_overwrite(forum, @bot_user_id)},
      {:overwrite, ForumLock.everyone_overwrite(forum)},
      {:tags, opening_tags},
      {:flags, expected_flags},
      {:tags, expected_tags},
      {:saved, @member, @forum_id}
    ]

    test_pid = self()
    expect(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum} end)
    expect(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)

    expect(Bot.ForumsMock, :put_overwrite, 2, fn @forum_id, overwrite ->
      send(test_pid, {:overwrite, overwrite})
      :ok
    end)

    expect(Bot.ForumsMock, :set_tags, 2, fn @forum_id, tags ->
      send(test_pid, {:tags, tags})
      :ok
    end)

    expect(Bot.ForumsMock, :set_flags, fn @forum_id, flags ->
      send(test_pid, {:flags, flags})
      expect(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, tagged_forum} end)
      :ok
    end)

    expect(Bot.ServerMock, :set_forum_channel, fn member, forum_id ->
      send(test_pid, {:saved, member, forum_id})
      :ok
    end)

    expect_start_here_posted(tagged_forum)

    outcome = SetUpForum.run(Bot.ForumsMock, Bot.ForumPostsMock, Bot.ServerMock, request)

    assert {outcome, received_in_order(length(expected_calls))} ==
             {{:locked, @forum_id, @post_id}, expected_calls}
  end

  # A rerun of /setup: set_flags expects no call, so writing the flags
  # fails the test.
  test "moderates the tags of a forum that already requires a tag in one write, leaving its flags" do
    request = %{member: @member, channel_id: @forum_id, channel_type: @forum_channel}
    forum = %Forum{forum() | flags: ForumLock.require_tag()}
    {:ok, {:moderate_tags, expected_tags}} = ForumLock.tag_lock(forum)
    test_pid = self()

    expect(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum} end)
    expect(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    expect(Bot.ForumsMock, :put_overwrite, 2, fn @forum_id, _overwrite -> :ok end)

    expect(Bot.ForumsMock, :set_tags, fn @forum_id, tags ->
      send(test_pid, {:tags, tags})
      :ok
    end)

    expect(Bot.ServerMock, :set_forum_channel, fn @member, @forum_id -> :ok end)
    expect_start_here_posted(locked_forum())

    outcome = SetUpForum.run(Bot.ForumsMock, Bot.ForumPostsMock, Bot.ServerMock, request)

    assert {outcome, received_in_order(1)} ==
             {{:locked, @forum_id, @post_id}, [{:tags, expected_tags}]}
  end

  # The server keeps only the forum; the post is the bot's, found again in
  # Discord on every run. It comes after the save: a forum the server did
  # not save is not the server's forum.
  test "posts and pins the Start here post once the server saved the forum" do
    request = %{member: @member, channel_id: @forum_id, channel_type: @forum_channel}
    forum = locked_forum()
    expected_calls = [:saved, {:created, @forum_id, [@start_here_tag_id]}, {:pinned, @post_id}]
    test_pid = self()

    stub_forums(%{fetch_forum: {:ok, forum}})

    expect(Bot.ServerMock, :set_forum_channel, fn @member, @forum_id ->
      send(test_pid, :saved)
      :ok
    end)

    expect(Bot.ForumPostsMock, :list_open_posts, fn @guild_id, @forum_id -> {:ok, []} end)
    expect(Bot.ForumPostsMock, :list_closed_posts, fn @forum_id -> {:ok, []} end)

    expect(Bot.ForumPostsMock, :create_post, fn forum_id, _title, tag_ids, _message ->
      send(test_pid, {:created, forum_id, tag_ids})
      {:ok, @post_id}
    end)

    expect(Bot.ForumPostsMock, :set_post_flags, fn post_id, _flags ->
      send(test_pid, {:pinned, post_id})
      :ok
    end)

    outcome = SetUpForum.run(Bot.ForumsMock, Bot.ForumPostsMock, Bot.ServerMock, request)

    assert {outcome, received_in_order(length(expected_calls))} ==
             {{:locked, @forum_id, @post_id}, expected_calls}
  end

  # The forum is locked and saved by then, so the outcome says so, with
  # the step of the post Discord refused, which the reply turns into the
  # permission to grant.
  test "says the forum is saved but the Start here post failed, and where, when Discord refuses it" do
    request = %{member: @member, channel_id: @forum_id, channel_type: @forum_channel}
    refusal = :missing_permissions
    expected = {:start_here_failed, @forum_id, :list_closed_posts, refusal}

    stub_forums(%{fetch_forum: {:ok, locked_forum()}})
    expect(Bot.ServerMock, :set_forum_channel, fn @member, @forum_id -> :ok end)
    expect(Bot.ForumPostsMock, :list_open_posts, fn @guild_id, @forum_id -> {:ok, []} end)
    expect(Bot.ForumPostsMock, :list_closed_posts, fn @forum_id -> {:error, refusal} end)

    assert SetUpForum.run(Bot.ForumsMock, Bot.ForumPostsMock, Bot.ServerMock, request) ==
             expected
  end

  # An admin can rename or delete the Start here tag between the lock and
  # posting. That is no refusal of Discord's, so it has an outcome of its
  # own. No listing is expected, so listing the posts fails the test.
  test "says the forum is saved but lost its Start here tag when the forum read again lacks it" do
    request = %{member: @member, channel_id: @forum_id, channel_type: @forum_channel}
    forum_without_tag = %Forum{locked_forum() | available_tags: []}
    expected = {:start_here_tag_missing, @forum_id}

    stub_forums(%{fetch_forum: {:ok, forum_without_tag}})
    expect(Bot.ServerMock, :set_forum_channel, fn @member, @forum_id -> :ok end)

    assert SetUpForum.run(Bot.ForumsMock, Bot.ForumPostsMock, Bot.ServerMock, request) ==
             expected
  end

  # No write is expected, so changing the forum or saving it fails the
  # test: a forum the bot cannot fully lock is left as it was.
  test "refuses a forum whose tags would exceed Discord's limit, changing nothing" do
    request = %{member: @member, channel_id: @forum_id, channel_type: @forum_channel}
    forum = %Forum{forum() | available_tags: admin_tags(14)}
    {:error, {:too_many_tags, expected_count}} = ForumLock.tags(forum)

    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum} end)
    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)

    assert SetUpForum.run(Bot.ForumsMock, Bot.ForumPostsMock, Bot.ServerMock, request) ==
             {:too_many_tags, @forum_id, expected_count}
  end

  # Someone added tags between the first read and the read back: the
  # overwrites, the opening tags and the flag are written by then, so the
  # outcome says the forum is partly locked. No call after the read back
  # is expected, so moderating the tags or saving the forum fails the test.
  test "says the forum is partly locked, saving nothing, when tags added during the setup leave no room" do
    request = %{member: @member, channel_id: @forum_id, channel_type: @forum_channel}

    crowded_forum = %Forum{
      forum()
      | available_tags: admin_tags(14),
        flags: ForumLock.require_tag()
    }

    {:error, {:too_many_tags, expected_count}} = ForumLock.tags(crowded_forum)

    Enum.each(
      [:fetch_forum, :bot_user_id, :put_overwrite, :put_overwrite, :set_tags, :set_flags],
      &expect_success/1
    )

    expect(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, crowded_forum} end)

    assert SetUpForum.run(Bot.ForumsMock, Bot.ForumPostsMock, Bot.ServerMock, request) ==
             {:too_many_tags_partly_locked, @forum_id, expected_count}
  end

  # Each row lists the calls that succeed before the refused one, in
  # order. No call after it is expected, so a step that runs after the
  # refusal fails the test, and so does saving the forum: a forum Discord
  # did not let the bot lock is never saved.
  for {label, succeeding_calls, failing_call, refusal, expected_step} <- [
        {"reading the forum", [], :fetch_forum, :missing_access, :read},
        {"writing the bot's overwrite", [:fetch_forum, :bot_user_id], :put_overwrite,
         :missing_permissions, :permissions},
        {"writing the @everyone overwrite", [:fetch_forum, :bot_user_id, :put_overwrite],
         :put_overwrite, :missing_permissions, :permissions},
        {"setting the tags", [:fetch_forum, :bot_user_id, :put_overwrite, :put_overwrite],
         :set_tags, :missing_permissions, :tags},
        {"setting the flags",
         [:fetch_forum, :bot_user_id, :put_overwrite, :put_overwrite, :set_tags], :set_flags,
         {:status, 500}, :flags},
        {"reading the forum back",
         [:fetch_forum, :bot_user_id, :put_overwrite, :put_overwrite, :set_tags, :set_flags],
         :fetch_forum, :missing_access, :read},
        {"moderating every tag",
         [
           :fetch_forum,
           :bot_user_id,
           :put_overwrite,
           :put_overwrite,
           :set_tags,
           :set_flags,
           :fetch_forum
         ], :set_tags, :missing_permissions, :tags}
      ] do
    test "stops at the step Discord refused, and saves nothing, when it refuses #{label}" do
      request = %{member: @member, channel_id: @forum_id, channel_type: @forum_channel}
      refusal = unquote(Macro.escape(refusal))
      expected = {:discord_refused, @forum_id, unquote(expected_step), refusal}

      Enum.each(unquote(succeeding_calls), &expect_success/1)
      expect_refusal(unquote(failing_call), refusal)

      assert SetUpForum.run(Bot.ForumsMock, Bot.ForumPostsMock, Bot.ServerMock, request) ==
               expected
    end
  end

  # Nostrum knows the bot's user from READY, so right after a reconnect it
  # may not yet: Discord refused nothing, and a moment later it works. No
  # write is expected, so the forum is left as it was.
  test "says the bot is still connecting, touching nothing, when its own user ID is unknown" do
    request = %{member: @member, channel_id: @forum_id, channel_type: @forum_channel}
    expected = {:still_connecting, @forum_id}

    expect_success(:fetch_forum)
    expect_refusal(:bot_user_id, :bot_user_unknown)

    assert SetUpForum.run(Bot.ForumsMock, Bot.ForumPostsMock, Bot.ServerMock, request) == expected
  end

  # The server client has already logged why; the reason it gives says
  # whether running /setup again may help, so the reply can tell.
  for reason <- [:unreachable, :unauthorized, :not_server_admin, :rejected] do
    test "says the forum is locked but not saved, and why, when the server is #{reason}" do
      request = %{member: @member, channel_id: @forum_id, channel_type: @forum_channel}
      expected = {:server_failed, @forum_id, unquote(reason)}

      stub_forums(%{})

      expect(Bot.ServerMock, :set_forum_channel, fn @member, @forum_id ->
        {:error, unquote(reason)}
      end)

      assert SetUpForum.run(Bot.ForumsMock, Bot.ForumPostsMock, Bot.ServerMock, request) ==
               expected
    end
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

  # The Start here post put in place once the forum is saved, in `forum`,
  # read again, which holds none of the bot's posts yet.
  defp expect_start_here_posted(forum) do
    expect(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum} end)
    expect(Bot.ForumPostsMock, :list_open_posts, fn @guild_id, @forum_id -> {:ok, []} end)
    expect(Bot.ForumPostsMock, :list_closed_posts, fn @forum_id -> {:ok, []} end)

    expect(Bot.ForumPostsMock, :create_post, fn @forum_id, _title, _tag_ids, _message ->
      {:ok, @post_id}
    end)

    expect(Bot.ForumPostsMock, :set_post_flags, fn @post_id, _flags -> :ok end)
  end

  # One call of the forums port that succeeds, on a forum that requires no
  # tag yet.
  defp expect_success(:fetch_forum),
    do: expect(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)

  defp expect_success(:bot_user_id),
    do: expect(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)

  defp expect_success(:put_overwrite),
    do: expect(Bot.ForumsMock, :put_overwrite, fn @forum_id, _overwrite -> :ok end)

  defp expect_success(:set_tags),
    do: expect(Bot.ForumsMock, :set_tags, fn @forum_id, _tags -> :ok end)

  defp expect_success(:set_flags),
    do: expect(Bot.ForumsMock, :set_flags, fn @forum_id, _flags -> :ok end)

  # One call of the forums port that Discord refuses with `refusal`.
  defp expect_refusal(:fetch_forum, refusal),
    do: expect(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:error, refusal} end)

  defp expect_refusal(:bot_user_id, refusal),
    do: expect(Bot.ForumsMock, :bot_user_id, fn -> {:error, refusal} end)

  defp expect_refusal(:put_overwrite, refusal),
    do: expect(Bot.ForumsMock, :put_overwrite, fn @forum_id, _overwrite -> {:error, refusal} end)

  defp expect_refusal(:set_tags, refusal),
    do: expect(Bot.ForumsMock, :set_tags, fn @forum_id, _tags -> {:error, refusal} end)

  defp expect_refusal(:set_flags, refusal),
    do: expect(Bot.ForumsMock, :set_flags, fn @forum_id, _flags -> {:error, refusal} end)

  # Every call of the forums port succeeds, except those `results` replace.
  defp stub_forums(results) do
    results =
      Map.merge(
        %{
          fetch_forum: {:ok, forum()},
          bot_user_id: {:ok, @bot_user_id},
          put_overwrite: :ok,
          set_tags: :ok,
          set_flags: :ok
        },
        results
      )

    stub(Bot.ForumsMock, :fetch_forum, fn _forum_id -> results.fetch_forum end)
    stub(Bot.ForumsMock, :bot_user_id, fn -> results.bot_user_id end)
    stub(Bot.ForumsMock, :put_overwrite, fn _forum_id, _overwrite -> results.put_overwrite end)
    stub(Bot.ForumsMock, :set_tags, fn _forum_id, _tags -> results.set_tags end)
    stub(Bot.ForumsMock, :set_flags, fn _forum_id, _flags -> results.set_flags end)
  end

  # The tags as Discord keeps them once written: each with an ID.
  defp created(tags) do
    for {%ForumTag{} = tag, n} <- Enum.with_index(tags, 1),
        do: %ForumTag{tag | id: tag.id || Integer.to_string(1_578_694_137_836_731_000 + n)}
  end

  defp admin_tags(count) do
    for n <- 1..count,
        do: %ForumTag{
          id: Integer.to_string(1_578_694_137_836_730_000 + n),
          name: "Topic #{n}",
          moderated: false,
          emoji_id: nil,
          emoji_name: nil
        }
  end

  # The forum as a rerun of /setup finds it: locked, requiring a tag, with
  # the bot's Start here tag, every tag moderated.
  defp locked_forum do
    %Forum{
      forum()
      | flags: ForumLock.require_tag(),
        available_tags: [
          %ForumTag{
            id: @start_here_tag_id,
            name: "Start here",
            moderated: true,
            emoji_id: nil,
            emoji_name: nil
          }
        ]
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
