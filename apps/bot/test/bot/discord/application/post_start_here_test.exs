defmodule Bot.Discord.Application.PostStartHereTest do
  use ExUnit.Case, async: true

  import Bot.Test.Mailbox
  import Mox

  alias Bot.Discord.Application.PostStartHere
  alias Bot.Discord.Domain.Forum
  alias Bot.Discord.Domain.ForumLock
  alias Bot.Discord.Domain.ForumPost
  alias Bot.Discord.Domain.ForumTag
  alias Bot.Discord.Domain.StartHere

  setup :set_mox_private
  setup :verify_on_exit!

  @guild_id "1100000000000000001"
  @forum_id "1578694137836732426"
  @bot_user_id "1578564390074974320"
  @start_here_tag_id "1578694137836731007"
  @post_id "1578694137836750001"
  @other_tag_id "1578694137836731001"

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

  # A rerun of /setup finds the post it made before: it gets the current
  # title and message, keeps the tags it has, and is pinned, its other
  # flags kept.
  test "updates the bot's Start here post found in the forum and pins it" do
    other_flags = 4
    tag_ids = [@other_tag_id, @start_here_tag_id]
    post = %ForumPost{our_post() | name: "Start", applied_tag_ids: tag_ids, flags: other_flags}

    expected_calls = [
      {:edit_post, @post_id, StartHere.title(), tag_ids},
      {:edit_message, @post_id, StartHere.message()},
      {:flags, @post_id, other_flags + @pinned}
    ]

    expect_listing([post], [])
    test_pid = self()

    expect(Bot.ForumPostsMock, :edit_post, fn post_id, title, tag_ids ->
      send(test_pid, {:edit_post, post_id, title, tag_ids})
      :ok
    end)

    expect(Bot.ForumPostsMock, :edit_first_message, fn post_id, message ->
      send(test_pid, {:edit_message, post_id, message})
      :ok
    end)

    expect(Bot.ForumPostsMock, :set_post_flags, fn post_id, flags ->
      send(test_pid, {:flags, post_id, flags})
      :ok
    end)

    outcome = PostStartHere.run(Bot.ForumsMock, Bot.ForumPostsMock, @forum_id, @bot_user_id)

    assert {outcome, received_in_order(length(expected_calls))} ==
             {{:ok, @post_id}, expected_calls}
  end

  # Discord lets a channel be renamed twice in 10 minutes, and Nostrum
  # waits out the limit, so a rerun soon after would hang on a rename that
  # changes nothing. No edit of the post is expected, so one fails the test.
  test "leaves the title and tags of the bot's Start here post that has its title" do
    post = our_post()

    expect_listing([post], [])
    expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message -> :ok end)
    expect(Bot.ForumPostsMock, :set_post_flags, fn @post_id, @pinned -> :ok end)

    assert PostStartHere.run(Bot.ForumsMock, Bot.ForumPostsMock, @forum_id, @bot_user_id) ==
             {:ok, @post_id}
  end

  # No flags write is expected, so pinning it again fails the test.
  test "leaves the bot's Start here post pinned when it already is" do
    post = %ForumPost{our_post() | flags: @pinned}

    expect_listing([post], [])
    expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message -> :ok end)

    assert PostStartHere.run(Bot.ForumsMock, Bot.ForumPostsMock, @forum_id, @bot_user_id) ==
             {:ok, @post_id}
  end

  # Discord refuses to edit a closed post, and a closed post cannot be
  # pinned: archiving one unpins it. A locked one only moderators reopen.
  for {label, archived?, locked?} <- [
        {"closed", true, false},
        {"locked", false, true},
        {"closed and locked", true, true}
      ] do
    test "reopens the bot's #{label} Start here post before editing and pinning it" do
      post = %ForumPost{our_post() | archived?: unquote(archived?), locked?: unquote(locked?)}

      expected_calls = [
        {:reopen, @post_id},
        {:edit_message, @post_id},
        {:flags, @post_id, @pinned}
      ]

      expect_listing([], [post])
      test_pid = self()

      expect(Bot.ForumPostsMock, :reopen_post, fn post_id ->
        send(test_pid, {:reopen, post_id})
        :ok
      end)

      expect(Bot.ForumPostsMock, :edit_first_message, fn post_id, _message ->
        send(test_pid, {:edit_message, post_id})
        :ok
      end)

      expect(Bot.ForumPostsMock, :set_post_flags, fn post_id, flags ->
        send(test_pid, {:flags, post_id, flags})
        :ok
      end)

      outcome = PostStartHere.run(Bot.ForumsMock, Bot.ForumPostsMock, @forum_id, @bot_user_id)

      assert {outcome, received_in_order(length(expected_calls))} ==
               {{:ok, @post_id}, expected_calls}
    end
  end

  # A moderator can delete the post's first message and keep the post, and
  # that message can never be edited again: the post is replaced by a new
  # one, which is then pinned.
  test "replaces the bot's Start here post whose first message was deleted, and pins the new one" do
    new_post_id = "1578694137836750009"
    post = %ForumPost{our_post() | flags: @pinned}

    expected_calls = [
      {:edit_message, @post_id},
      {:delete, @post_id},
      {:create, @forum_id, StartHere.title(), [@start_here_tag_id], StartHere.message()},
      {:flags, new_post_id, @pinned}
    ]

    expect_listing([post], [])
    test_pid = self()

    expect(Bot.ForumPostsMock, :edit_first_message, fn post_id, _message ->
      send(test_pid, {:edit_message, post_id})
      {:error, :unknown_message}
    end)

    expect(Bot.ForumPostsMock, :delete_post, fn post_id ->
      send(test_pid, {:delete, post_id})
      :ok
    end)

    expect(Bot.ForumPostsMock, :create_post, fn forum_id, title, tag_ids, message ->
      send(test_pid, {:create, forum_id, title, tag_ids, message})
      {:ok, new_post_id}
    end)

    expect(Bot.ForumPostsMock, :set_post_flags, fn post_id, flags ->
      send(test_pid, {:flags, post_id, flags})
      :ok
    end)

    outcome = PostStartHere.run(Bot.ForumsMock, Bot.ForumPostsMock, @forum_id, @bot_user_id)

    assert {outcome, received_in_order(length(expected_calls))} ==
             {{:ok, new_post_id}, expected_calls}
  end

  # A rerun that raced another, or a post a Discord server admin had unpinned,
  # leaves several of the bot's: only the one kept stays.
  test "deletes the bot's other Start here posts, open or closed, before updating the one kept" do
    kept = %ForumPost{our_post() | flags: @pinned}
    open_extra = %ForumPost{our_post() | id: "1578694137836750002"}
    closed_extra = %ForumPost{our_post() | id: "1578694137836750003", archived?: true}

    expected_calls = [
      {:delete, open_extra.id},
      {:delete, closed_extra.id},
      {:edit_message, @post_id}
    ]

    expect_listing([kept, open_extra], [closed_extra])
    test_pid = self()

    expect(Bot.ForumPostsMock, :delete_post, 2, fn post_id ->
      send(test_pid, {:delete, post_id})
      :ok
    end)

    expect(Bot.ForumPostsMock, :edit_first_message, fn post_id, _message ->
      send(test_pid, {:edit_message, post_id})
      :ok
    end)

    outcome = PostStartHere.run(Bot.ForumsMock, Bot.ForumPostsMock, @forum_id, @bot_user_id)

    assert {outcome, received_in_order(length(expected_calls))} ==
             {{:ok, @post_id}, expected_calls}
  end

  # The open and closed posts come from two listings, the closed one read
  # last, so a post closed between them, by auto-archive or a moderator,
  # is in both: it is one post, not a duplicate of itself, and it is now
  # closed, its pin cleared by Discord, so it is reopened and pinned again.
  # No delete is expected, so one fails the test.
  test "treats the bot's Start here post found in both listings as the closed post it now is" do
    open_copy = %ForumPost{our_post() | flags: @pinned}
    closed_copy = %ForumPost{our_post() | archived?: true}

    expected_calls = [
      {:reopen, @post_id},
      {:edit_message, @post_id},
      {:flags, @post_id, @pinned}
    ]

    expect_listing([open_copy], [closed_copy])
    test_pid = self()

    expect(Bot.ForumPostsMock, :reopen_post, fn post_id ->
      send(test_pid, {:reopen, post_id})
      :ok
    end)

    expect(Bot.ForumPostsMock, :edit_first_message, fn post_id, _message ->
      send(test_pid, {:edit_message, post_id})
      :ok
    end)

    expect(Bot.ForumPostsMock, :set_post_flags, fn post_id, flags ->
      send(test_pid, {:flags, post_id, flags})
      :ok
    end)

    outcome = PostStartHere.run(Bot.ForumsMock, Bot.ForumPostsMock, @forum_id, @bot_user_id)

    assert {outcome, received_in_order(length(expected_calls))} ==
             {{:ok, @post_id}, expected_calls}
  end

  # Discord refuses to pin a second post in a forum (30047), so the pinned
  # post of someone else, such as a moderator's, is unpinned first, its
  # other flags kept. It is not the bot's, so nothing else touches it.
  test "unpins another pinned post, keeping its other flags, before pinning the Start here post" do
    other_flags = 4
    other_post_id = "1578694137836760001"

    pinned_post = %ForumPost{
      id: other_post_id,
      owner_id: "80351110224678912",
      name: "Rules",
      applied_tag_ids: [@other_tag_id],
      flags: other_flags + @pinned,
      archived?: false,
      locked?: false
    }

    expected_calls = [
      {:create, @forum_id},
      {:flags, other_post_id, other_flags},
      {:flags, @post_id, @pinned}
    ]

    expect_listing([pinned_post], [])
    test_pid = self()

    expect(Bot.ForumPostsMock, :create_post, fn forum_id, _title, _tag_ids, _message ->
      send(test_pid, {:create, forum_id})
      {:ok, @post_id}
    end)

    expect(Bot.ForumPostsMock, :set_post_flags, 2, fn post_id, flags ->
      send(test_pid, {:flags, post_id, flags})
      :ok
    end)

    outcome = PostStartHere.run(Bot.ForumsMock, Bot.ForumPostsMock, @forum_id, @bot_user_id)

    assert {outcome, received_in_order(length(expected_calls))} ==
             {{:ok, @post_id}, expected_calls}
  end

  # Each row names the forum it runs on, :kept holding a locked post of
  # the bot's under an old title, another of the bot's and someone else's
  # pinned post, :created only that pinned post, then the calls that succeed
  # before the refused one, in order. No call after it is expected, so a
  # step that runs after the refusal fails the test.
  for {label, forum, succeeding_calls, failing_call, expected_step} <- [
        {"reading the forum", :created, [], :read, :read},
        {"listing the open posts", :created, [:read], :list_open, :list_open_posts},
        {"listing the closed posts", :created, [:read, :list_open], :list_closed,
         :list_closed_posts},
        {"deleting a post of the bot's", :kept, [:read, :list_open, :list_closed], :delete,
         :delete},
        {"reopening the post", :kept, [:read, :list_open, :list_closed, :delete], :reopen,
         :reopen},
        {"retitling the post", :kept, [:read, :list_open, :list_closed, :delete, :reopen],
         :edit_post, :edit_post},
        {"editing its message", :kept,
         [:read, :list_open, :list_closed, :delete, :reopen, :edit_post], :edit_message,
         :edit_message},
        {"creating the post", :created, [:read, :list_open, :list_closed], :create, :create},
        {"unpinning the other pinned post", :created, [:read, :list_open, :list_closed, :create],
         :set_flags, :unpin},
        {"pinning the post", :kept,
         [
           :read,
           :list_open,
           :list_closed,
           :delete,
           :reopen,
           :edit_post,
           :edit_message,
           :set_flags
         ], :set_flags, :pin}
      ] do
    test "stops at the step Discord refused when it refuses #{label}" do
      refusal = :missing_permissions
      expected = {:refused, unquote(expected_step), refusal}
      {open_posts, closed_posts} = forum_posts(unquote(forum))

      Enum.each(unquote(succeeding_calls), &expect_success(&1, open_posts, closed_posts))
      expect_refusal(unquote(failing_call), refusal)

      assert PostStartHere.run(Bot.ForumsMock, Bot.ForumPostsMock, @forum_id, @bot_user_id) ==
               expected
    end
  end

  # A Discord server admin can rename or delete the Start here tag between the
  # lock and this read; a post without it cannot be created in a forum that
  # requires a tag, and a rerun of /setup puts the tag back. No call after the
  # read is expected, so listing or writing the posts fails the test.
  test "stops after reading the forum when it has no Start here tag" do
    forum = %Forum{locked_forum() | available_tags: []}
    expected = :start_here_tag_missing

    expect(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum} end)

    assert PostStartHere.run(Bot.ForumsMock, Bot.ForumPostsMock, @forum_id, @bot_user_id) ==
             expected
  end

  defp forum_posts(:created), do: {[someone_elses_pinned_post()], []}

  defp forum_posts(:kept) do
    kept = %ForumPost{our_post() | name: "Start", locked?: true}
    extra = %ForumPost{our_post() | id: "1578694137836750002"}
    {[kept, extra, someone_elses_pinned_post()], []}
  end

  defp someone_elses_pinned_post do
    %ForumPost{
      id: "1578694137836760001",
      owner_id: "80351110224678912",
      name: "Rules",
      applied_tag_ids: [@other_tag_id],
      flags: @pinned,
      archived?: false,
      locked?: false
    }
  end

  # One call of the ports that succeeds.
  defp expect_success(:read, _open_posts, _closed_posts),
    do: expect(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, locked_forum()} end)

  defp expect_success(:list_open, open_posts, _closed_posts),
    do:
      expect(Bot.ForumPostsMock, :list_open_posts, fn _guild_id, _forum -> {:ok, open_posts} end)

  defp expect_success(:list_closed, _open_posts, closed_posts),
    do: expect(Bot.ForumPostsMock, :list_closed_posts, fn _forum -> {:ok, closed_posts} end)

  defp expect_success(:delete, _open_posts, _closed_posts),
    do: expect(Bot.ForumPostsMock, :delete_post, fn _post_id -> :ok end)

  defp expect_success(:reopen, _open_posts, _closed_posts),
    do: expect(Bot.ForumPostsMock, :reopen_post, fn _post_id -> :ok end)

  defp expect_success(:edit_post, _open_posts, _closed_posts),
    do: expect(Bot.ForumPostsMock, :edit_post, fn _post_id, _title, _tags -> :ok end)

  defp expect_success(:edit_message, _open_posts, _closed_posts),
    do: expect(Bot.ForumPostsMock, :edit_first_message, fn _post_id, _message -> :ok end)

  defp expect_success(:create, _open_posts, _closed_posts),
    do:
      expect(Bot.ForumPostsMock, :create_post, fn _forum, _title, _tags, _msg ->
        {:ok, @post_id}
      end)

  defp expect_success(:set_flags, _open_posts, _closed_posts),
    do: expect(Bot.ForumPostsMock, :set_post_flags, fn _post_id, _flags -> :ok end)

  # One call of the ports that Discord refuses with `refusal`.
  defp expect_refusal(:read, refusal),
    do: expect(Bot.ForumsMock, :fetch_forum, fn _forum -> {:error, refusal} end)

  defp expect_refusal(:list_open, refusal),
    do:
      expect(Bot.ForumPostsMock, :list_open_posts, fn _guild_id, _forum -> {:error, refusal} end)

  defp expect_refusal(:list_closed, refusal),
    do: expect(Bot.ForumPostsMock, :list_closed_posts, fn _forum -> {:error, refusal} end)

  defp expect_refusal(:delete, refusal),
    do: expect(Bot.ForumPostsMock, :delete_post, fn _post_id -> {:error, refusal} end)

  defp expect_refusal(:reopen, refusal),
    do: expect(Bot.ForumPostsMock, :reopen_post, fn _post_id -> {:error, refusal} end)

  defp expect_refusal(:edit_post, refusal),
    do:
      expect(Bot.ForumPostsMock, :edit_post, fn _post_id, _title, _tags -> {:error, refusal} end)

  defp expect_refusal(:edit_message, refusal),
    do:
      expect(Bot.ForumPostsMock, :edit_first_message, fn _post_id, _msg -> {:error, refusal} end)

  defp expect_refusal(:create, refusal),
    do:
      expect(Bot.ForumPostsMock, :create_post, fn _forum, _title, _tags, _msg ->
        {:error, refusal}
      end)

  defp expect_refusal(:set_flags, refusal),
    do: expect(Bot.ForumPostsMock, :set_post_flags, fn _post_id, _flags -> {:error, refusal} end)

  # Reading the locked forum and listing its posts, which succeed with
  # `open_posts` and `closed_posts`.
  defp expect_listing(open_posts, closed_posts) do
    expect(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, locked_forum()} end)
    expect(Bot.ForumPostsMock, :list_open_posts, fn @guild_id, @forum_id -> {:ok, open_posts} end)
    expect(Bot.ForumPostsMock, :list_closed_posts, fn @forum_id -> {:ok, closed_posts} end)
  end

  # The bot's Start here post, open, not pinned, as it should be.
  defp our_post do
    %ForumPost{
      id: @post_id,
      owner_id: @bot_user_id,
      name: StartHere.title(),
      applied_tag_ids: [@start_here_tag_id],
      flags: 0,
      archived?: false,
      locked?: false
    }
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
          id: @other_tag_id,
          name: "Gauging interest",
          moderated: true,
          emoji_id: nil,
          emoji_name: nil
        },
        %ForumTag{
          id: @start_here_tag_id,
          name: ForumLock.start_here_tag(),
          moderated: true,
          emoji_id: nil,
          emoji_name: nil
        }
      ],
      flags: ForumLock.require_tag()
    }
  end
end
