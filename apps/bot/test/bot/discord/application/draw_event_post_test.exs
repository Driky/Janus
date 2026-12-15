defmodule Bot.Discord.Application.DrawEventPostTest do
  use ExUnit.Case, async: true

  import Bot.Test.Mailbox
  import Mox

  alias Bot.Discord.Application.DrawEventPost
  alias Bot.Discord.Domain.DatePoll
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventForumPost
  alias Bot.Discord.Domain.EventOrganizer
  alias Bot.Discord.Domain.EventSchedule
  alias Bot.Discord.Domain.Forum
  alias Bot.Discord.Domain.ForumPost
  alias Bot.Discord.Domain.ForumTag
  alias Bot.Discord.Domain.StatusCard

  setup :set_mox_private
  setup :verify_on_exit!

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @guild_id "1100000000000000001"
  @forum_id "1578694137836732426"
  @bot_user_id "1578564390074974320"
  @picking_a_date_tag_id "1578694137836731002"
  @scheduled_tag_id "1578694137836731003"
  @cancelled_tag_id "1578694137836731006"
  @done_tag_id "1578694137836731005"
  @post_id "1578694137836750001"

  # A draft, or an event no longer there: a reader acting for no Person
  # sees neither, and there is no post to draw.
  test "draws nothing for an event the server does not show a reader acting for no Person" do
    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:error, :not_found} end)

    assert DrawEventPost.run(ports(), @event_id) == {:ok, :not_published}
  end

  # No post recorded, and none of the bot's in the forum carries the
  # event's post marker: the post is created in the forum fixed at
  # publish, titled and tagged, its status card first, then recorded.
  test "creates the post of a published event that has none, with its title, tag and status card, and records it" do
    published = event()

    expected_create =
      {:create, @forum_id, StatusCard.post_title(published), [@scheduled_tag_id],
       %{embed: StatusCard.card(published)}}

    test_pid = self()

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, published} end)
    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    expect(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    expect(Bot.ForumPostsMock, :list_open_posts, 2, fn @guild_id, @forum_id -> {:ok, []} end)
    expect(Bot.ForumPostsMock, :list_recent_closed_posts, 2, fn @forum_id -> {:ok, []} end)

    expect(Bot.ForumPostsMock, :create_post, fn forum_id, title, tag_ids, message ->
      send(test_pid, {:create, forum_id, title, tag_ids, message})
      {:ok, @post_id}
    end)

    expect(Bot.ServerMock, :record_forum_post, fn @event_id, @post_id ->
      {:ok,
       %{published | forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id}}}
    end)

    assert DrawEventPost.run(ports(), @event_id) == {:ok, :drawn}
    assert_received ^expected_create
  end

  # An event cancelled before its post was recorded (its publishing's
  # handler failed, say) still gets one, which says it is off: created with
  # the Cancelled tag, recorded, then closed and locked.
  test "creates the post of a cancelled event that has none with the Cancelled tag, records it, then closes and locks it" do
    cancelled = event(%{status: "cancelled"})
    test_pid = self()

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, cancelled} end)
    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    stub(Bot.ForumPostsMock, :list_open_posts, fn @guild_id, @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)

    expect(Bot.ForumPostsMock, :create_post, fn @forum_id, _title, tag_ids, _message ->
      send(test_pid, {:created, tag_ids})
      {:ok, @post_id}
    end)

    expect(Bot.ServerMock, :record_forum_post, fn @event_id, @post_id ->
      send(test_pid, :recorded)

      {:ok,
       %{cancelled | forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id}}}
    end)

    expect(Bot.ForumPostsMock, :close_and_lock_post, fn @post_id ->
      send(test_pid, :closed_and_locked)
      :ok
    end)

    assert DrawEventPost.run(ports(), @event_id) == {:ok, :drawn}

    assert received_in_order(3) == [
             {:created, [@cancelled_tag_id]},
             :recorded,
             :closed_and_locked
           ]
  end

  # An event archived before its post was recorded (its publishing's
  # handler failed, say) still gets one, which says it took place:
  # created with the Done tag, recorded, then closed and locked.
  test "creates the post of a done event that has none with the Done tag, records it, then closes and locks it" do
    done = event(%{status: "done"})
    test_pid = self()

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, done} end)
    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    stub(Bot.ForumPostsMock, :list_open_posts, fn @guild_id, @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)

    expect(Bot.ForumPostsMock, :create_post, fn @forum_id, _title, tag_ids, _message ->
      send(test_pid, {:created, tag_ids})
      {:ok, @post_id}
    end)

    expect(Bot.ServerMock, :record_forum_post, fn @event_id, @post_id ->
      send(test_pid, :recorded)

      {:ok, %{done | forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id}}}
    end)

    expect(Bot.ForumPostsMock, :close_and_lock_post, fn @post_id ->
      send(test_pid, :closed_and_locked)
      :ok
    end)

    assert DrawEventPost.run(ports(), @event_id) == {:ok, :drawn}

    assert received_in_order(3) == [
             {:created, [@done_tag_id]},
             :recorded,
             :closed_and_locked
           ]
  end

  # Another run created its post too, after this one looked: once this
  # run's post is recorded, the other is a duplicate, and this run's sweep
  # deletes it (the other run, losing the record, would sweep too).
  test "deletes, once it records the post it created, another marked post of the bot's" do
    published = event()
    title = StatusCard.post_title(published)
    other_id = "1578694137836750007"
    test_pid = self()

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, published} end)
    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)

    expect(Bot.ForumPostsMock, :list_open_posts, 2, fn @guild_id, @forum_id ->
      if Process.put(:listed_once?, true),
        do: {:ok, [post(@post_id, @bot_user_id, title), post(other_id, @bot_user_id, title)]},
        else: {:ok, []}
    end)

    expect(Bot.ForumPostsMock, :list_recent_closed_posts, 2, fn @forum_id -> {:ok, []} end)

    stub(Bot.ForumPostsMock, :fetch_first_message, fn _post_id ->
      {:ok, %{footer: StatusCard.post_marker(@event_id)}}
    end)

    expect(Bot.ForumPostsMock, :create_post, fn _forum_id, _title, _tag_ids, _message ->
      {:ok, @post_id}
    end)

    expect(Bot.ServerMock, :record_forum_post, fn @event_id, @post_id ->
      {:ok,
       %{published | forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id}}}
    end)

    expect(Bot.ForumPostsMock, :delete_post, fn ^other_id ->
      send(test_pid, {:deleted, other_id})
      :ok
    end)

    assert DrawEventPost.run(ports(), @event_id) == {:ok, :drawn}
    assert_received {:deleted, ^other_id}
  end

  # A run that created the post and crashed before recording it, or whose
  # record failed: the next run finds the post by its owner, title and
  # post marker, and records it rather than create another. Only the bot's
  # posts titled as the event are read, open or recently closed.
  test "records the post of the bot's that carries the event's post marker rather than create one" do
    published = event()
    title = StatusCard.post_title(published)
    found_id = "1578694137836750005"
    other_event_id = "1578694137836750004"

    open_posts = [
      post("1578694137836750002", "80351110224678912", title),
      post("1578694137836750003", @bot_user_id, "Questions"),
      post(other_event_id, @bot_user_id, title)
    ]

    closed_posts = [post(found_id, @bot_user_id, title)]

    expect(Bot.ServerMock, :get_event, 2, fn @event_id, nil -> {:ok, published} end)
    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    stub(Bot.ForumPostsMock, :list_open_posts, fn @guild_id, @forum_id -> {:ok, open_posts} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, closed_posts} end)

    stub(Bot.ForumPostsMock, :fetch_first_message, fn
      ^other_event_id ->
        {:ok, %{footer: StatusCard.post_marker("0193f1a2-7b3c-7def-8123-000000000000")}}

      ^found_id ->
        {:ok, %{footer: StatusCard.post_marker(@event_id)}}
    end)

    expect(Bot.ForumPostsMock, :create_post, 0, fn _forum_id, _title, _tag_ids, _message ->
      {:ok, @post_id}
    end)

    expect(Bot.ServerMock, :record_forum_post, fn @event_id, ^found_id ->
      {:ok,
       %{published | forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: found_id}}}
    end)

    # Once recorded, it is redrawn and the forum swept, as any post recorded.
    stub(Bot.ForumPostsMock, :fetch_post, fn ^found_id -> {:ok, hd(closed_posts)} end)
    stub(Bot.ForumPostsMock, :edit_first_message, fn ^found_id, _message -> :ok end)

    assert DrawEventPost.run(ports(), @event_id) == {:ok, :drawn}
  end

  # A recurring event ("Board games night") has a post of the bot's with
  # the same title for each earlier event. A post of this event can only
  # have been created once the event existed: a post's snowflake and the
  # EventId (a UUIDv7) both carry their creation time, so the older posts
  # are passed over without reading their first message.
  test "never reads the first message of the bot's posts titled as the event that were created before it" do
    published = event()
    title = StatusCard.post_title(published)

    older_posts =
      for id <- ["1246251869798400000", "1278967440998400000", "1299938960998400000"],
          do: post(id, @bot_user_id, title)

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, published} end)
    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    stub(Bot.ForumPostsMock, :list_open_posts, fn @guild_id, @forum_id -> {:ok, older_posts} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)
    expect(Bot.ForumPostsMock, :fetch_first_message, 0, fn _post_id -> {:ok, %{footer: ""}} end)

    expect(Bot.ForumPostsMock, :create_post, fn _forum_id, _title, _tag_ids, _message ->
      {:ok, @post_id}
    end)

    expect(Bot.ServerMock, :record_forum_post, fn @event_id, @post_id -> {:ok, published} end)

    assert DrawEventPost.run(ports(), @event_id) == {:ok, :drawn}
  end

  # The post's time is Discord's clock and the EventId's the server's,
  # which may differ by a little: a post that seems created up to a minute
  # before its event can still be its post.
  test "records a marked post of the bot's that seems created up to a minute before the event" do
    published = event()
    seemingly_earlier_id = "1320599044380164096"
    found = post(seemingly_earlier_id, @bot_user_id, StatusCard.post_title(published))

    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, published} end)
    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    stub(Bot.ForumPostsMock, :list_open_posts, fn @guild_id, @forum_id -> {:ok, [found]} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)

    stub(Bot.ForumPostsMock, :fetch_first_message, fn ^seemingly_earlier_id ->
      {:ok, %{footer: StatusCard.post_marker(@event_id)}}
    end)

    expect(Bot.ServerMock, :record_forum_post, fn @event_id, ^seemingly_earlier_id ->
      {:ok,
       %{
         published
         | forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: seemingly_earlier_id}
       }}
    end)

    stub(Bot.ForumPostsMock, :fetch_post, fn ^seemingly_earlier_id -> {:ok, found} end)
    stub(Bot.ForumPostsMock, :edit_first_message, fn ^seemingly_earlier_id, _message -> :ok end)

    assert DrawEventPost.run(ports(), @event_id) == {:ok, :drawn}
  end

  # The sweep lists the forum again, since another run may have created a
  # post meanwhile, but a first message the run read when it looked for
  # the post says the same: a post's marker never changes.
  test "reads the first message of a post at most once in a run that looks for the post and then sweeps" do
    published = event()
    title = StatusCard.post_title(published)
    other_event_post_id = "1578694137836750003"
    other_event_post = post(other_event_post_id, @bot_user_id, title)
    test_pid = self()

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, published} end)
    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)

    stub(Bot.ForumPostsMock, :list_open_posts, fn @guild_id, @forum_id ->
      {:ok, [other_event_post]}
    end)

    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)

    stub(Bot.ForumPostsMock, :fetch_first_message, fn post_id ->
      send(test_pid, {:read, post_id})
      {:ok, %{footer: StatusCard.post_marker("0193f1a2-7b3c-7def-8123-000000000000")}}
    end)

    expect(Bot.ForumPostsMock, :create_post, fn _forum_id, _title, _tag_ids, _message ->
      {:ok, @post_id}
    end)

    expect(Bot.ServerMock, :record_forum_post, fn @event_id, @post_id -> {:ok, published} end)

    assert DrawEventPost.run(ports(), @event_id) == {:ok, :drawn}
    assert received_in_order(1) == [{:read, other_event_post_id}]
    refute_received {:read, _post_id}
  end

  # A post found was drawn by a run that stopped before recording it, from
  # the event as it was then: once recorded it is redrawn like any post
  # recorded, so its card, title and tag show the event as it is now.
  test "redraws the post it found once it records it" do
    published = event()

    found = %{
      post(@post_id, @bot_user_id, published.title)
      | applied_tag_ids: ["1578694137836731001"]
    }

    expected_message = %{embed: StatusCard.card(published)}
    test_pid = self()

    expect(Bot.ServerMock, :get_event, 2, fn @event_id, nil -> {:ok, published} end)
    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    stub(Bot.ForumPostsMock, :list_open_posts, fn @guild_id, @forum_id -> {:ok, [found]} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)

    stub(Bot.ForumPostsMock, :fetch_first_message, fn @post_id ->
      {:ok, %{footer: StatusCard.post_marker(@event_id)}}
    end)

    expect(Bot.ServerMock, :record_forum_post, fn @event_id, @post_id ->
      {:ok,
       %{published | forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id}}}
    end)

    expect(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, found} end)

    expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, ^expected_message ->
      send(test_pid, :card_redrawn)
      :ok
    end)

    expect(Bot.ForumPostsMock, :edit_post, fn @post_id, _title, [@scheduled_tag_id] ->
      send(test_pid, :retagged)
      :ok
    end)

    assert DrawEventPost.run(ports(), @event_id) == {:ok, :drawn}
    assert received_in_order(2) == [:card_redrawn, :retagged]
  end

  # The post recorded is redrawn in place: its status card edited, its
  # title and tags left as they are when they are right, since Discord
  # allows two renames in 10 minutes.
  test "redraws the status card of the post recorded, leaving a title and tag that are right" do
    published =
      event(%{forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id}})

    expected_message = %{embed: StatusCard.card(published)}

    stub_no_other_posts()
    expect(Bot.ServerMock, :get_event, 2, fn @event_id, nil -> {:ok, published} end)

    expect(Bot.ForumPostsMock, :fetch_post, fn @post_id ->
      {:ok, post(@post_id, @bot_user_id, published.title)}
    end)

    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, ^expected_message -> :ok end)
    expect(Bot.ForumPostsMock, :edit_post, 0, fn _post_id, _title, _tag_ids -> :ok end)

    assert DrawEventPost.run(ports(), @event_id) == {:ok, :drawn}
  end

  # The sweep never deletes the post recorded, so whether its status card
  # carries the marker does not matter to it.
  test "never reads the first message of the post recorded when it sweeps" do
    published =
      event(%{forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id}})

    recorded = post(@post_id, @bot_user_id, published.title)

    expect(Bot.ServerMock, :get_event, 2, fn @event_id, nil -> {:ok, published} end)
    expect(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, recorded} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    stub(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message -> :ok end)
    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumPostsMock, :list_open_posts, fn @guild_id, @forum_id -> {:ok, [recorded]} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)
    expect(Bot.ForumPostsMock, :fetch_first_message, 0, fn _post_id -> {:ok, %{footer: nil}} end)

    assert DrawEventPost.run(ports(), @event_id) == {:ok, :drawn}
  end

  # The sweep deletes duplicates only: never the post recorded, never a
  # post the bot does not own (a member's titled as the event), never one
  # without this event's marker (another event of the same title, or a
  # post whose status card a moderator deleted).
  test "keeps, when it sweeps, the post recorded and the posts not the bot's or not carrying the event's marker" do
    published =
      event(%{forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id}})

    title = published.title
    members_id = "1578694137836750002"
    other_event_post_id = "1578694137836750003"
    card_gone_id = "1578694137836750004"

    open_posts = [
      post(@post_id, @bot_user_id, title),
      post(members_id, "80351110224678912", title),
      post(other_event_post_id, @bot_user_id, title)
    ]

    expect(Bot.ServerMock, :get_event, 2, fn @event_id, nil -> {:ok, published} end)

    expect(Bot.ForumPostsMock, :fetch_post, fn @post_id ->
      {:ok, post(@post_id, @bot_user_id, title)}
    end)

    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message -> :ok end)
    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    expect(Bot.ForumPostsMock, :list_open_posts, fn @guild_id, @forum_id -> {:ok, open_posts} end)

    expect(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id ->
      {:ok, [post(card_gone_id, @bot_user_id, title)]}
    end)

    stub(Bot.ForumPostsMock, :fetch_first_message, fn
      @post_id ->
        {:ok, %{footer: StatusCard.post_marker(@event_id)}}

      ^other_event_post_id ->
        {:ok, %{footer: StatusCard.post_marker("0193f1a2-7b3c-7def-8123-000000000000")}}

      ^card_gone_id ->
        {:error, :unknown_message}
    end)

    expect(Bot.ForumPostsMock, :delete_post, 0, fn _post_id -> :ok end)

    assert DrawEventPost.run(ports(), @event_id) == {:ok, :drawn}
  end

  # The post is recorded and drawn before the sweep: a sweep Discord
  # refuses (a permission on the closed posts missing, say) does not fail
  # the run, which says why it stopped; the next run sweeps again.
  for {label, closed_posts, first_message, expected_failure} <- [
        {"list the forum's closed posts", {:error, :missing_access}, {:ok, %{footer: nil}},
         {:list_closed_posts, :missing_access}},
        {"read a post's first message", {:ok, []}, {:error, :missing_access},
         {:fetch_first_message, :missing_access}}
      ] do
    test "ends with the post drawn when Discord refuses to #{label} in the sweep" do
      published =
        event(%{forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id}})

      candidate = post("1578694137836750002", @bot_user_id, published.title)

      expect(Bot.ServerMock, :get_event, 2, fn @event_id, nil -> {:ok, published} end)

      expect(Bot.ForumPostsMock, :fetch_post, fn @post_id ->
        {:ok, post(@post_id, @bot_user_id, published.title)}
      end)

      stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
      expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message -> :ok end)
      stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)

      stub(Bot.ForumPostsMock, :list_open_posts, fn @guild_id, @forum_id -> {:ok, [candidate]} end)

      stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id ->
        unquote(Macro.escape(closed_posts))
      end)

      stub(Bot.ForumPostsMock, :fetch_first_message, fn _post_id ->
        unquote(Macro.escape(first_message))
      end)

      assert DrawEventPost.run(ports(), @event_id) ==
               {:ok, {:sweep_stopped, unquote(Macro.escape(expected_failure))}}
    end
  end

  # Discord closes a quiet post on its own, and refuses an edit to a closed
  # one. The post is reopened first; a lock a moderator put on it stays.
  test "reopens a closed post recorded before it redraws it, leaving its lock" do
    published =
      event(%{forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id}})

    closed = %{post(@post_id, @bot_user_id, published.title) | archived?: true, locked?: true}
    test_pid = self()

    stub_no_other_posts()
    # Read again once the post is redrawn, as every run that redraws the
    # post of an event it read not cancelled does.
    expect(Bot.ServerMock, :get_event, 2, fn @event_id, nil -> {:ok, published} end)
    expect(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, closed} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)

    expect(Bot.ForumPostsMock, :reopen_closed_post, fn @post_id ->
      send(test_pid, :reopened)
      :ok
    end)

    expect(Bot.ForumPostsMock, :reopen_post, 0, fn _post_id -> :ok end)

    expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message ->
      send(test_pid, :card_redrawn)
      :ok
    end)

    assert DrawEventPost.run(ports(), @event_id) == {:ok, :drawn}
    assert received_in_order(2) == [:reopened, :card_redrawn]
  end

  # A cancelled event's post says so, then is closed and locked: no one
  # but moderators writes in it again. Discord refuses to edit a closed
  # post (50083), so the card and the tag come first.
  test "redraws the post of a cancelled event with the Cancelled tag, then closes and locks it" do
    cancelled =
      event(%{
        status: "cancelled",
        forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id}
      })

    expected_steps = [
      {:card_redrawn, %{embed: StatusCard.card(cancelled)}},
      {:retagged, [@cancelled_tag_id]},
      :closed_and_locked
    ]

    test_pid = self()

    stub_no_other_posts()
    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, cancelled} end)

    expect(Bot.ForumPostsMock, :fetch_post, fn @post_id ->
      {:ok, post(@post_id, @bot_user_id, cancelled.title)}
    end)

    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)

    expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, message ->
      send(test_pid, {:card_redrawn, message})
      :ok
    end)

    expect(Bot.ForumPostsMock, :edit_post, fn @post_id, _title, tag_ids ->
      send(test_pid, {:retagged, tag_ids})
      :ok
    end)

    expect(Bot.ForumPostsMock, :close_and_lock_post, fn @post_id ->
      send(test_pid, :closed_and_locked)
      :ok
    end)

    assert DrawEventPost.run(ports(), @event_id) == {:ok, :drawn}
    assert received_in_order(3) == expected_steps
  end

  # A done event's post says it took place, then is closed and locked, as
  # a cancelled one's is: the event is over for good.
  test "redraws the post of a done event with the Done tag, then closes and locks it" do
    done =
      event(%{
        status: "done",
        forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id}
      })

    expected_steps = [
      {:card_redrawn, %{embed: StatusCard.card(done)}},
      {:retagged, [@done_tag_id]},
      :closed_and_locked
    ]

    test_pid = self()

    stub_no_other_posts()
    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, done} end)

    expect(Bot.ForumPostsMock, :fetch_post, fn @post_id ->
      {:ok, post(@post_id, @bot_user_id, done.title)}
    end)

    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)

    expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, message ->
      send(test_pid, {:card_redrawn, message})
      :ok
    end)

    expect(Bot.ForumPostsMock, :edit_post, fn @post_id, _title, tag_ids ->
      send(test_pid, {:retagged, tag_ids})
      :ok
    end)

    expect(Bot.ForumPostsMock, :close_and_lock_post, fn @post_id ->
      send(test_pid, :closed_and_locked)
      :ok
    end)

    assert DrawEventPost.run(ports(), @event_id) == {:ok, :drawn}
    assert received_in_order(3) == expected_steps
  end

  # A redraw after the post was closed and locked, a moderator's edit or
  # a replayed EventCancelled: Discord refuses to edit a closed post, so
  # it is reopened, its lock kept, redrawn, then closed and locked again.
  test "reopens a cancelled event's closed and locked post, redraws it, then closes and locks it again" do
    cancelled =
      event(%{
        status: "cancelled",
        forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id}
      })

    closed = %{
      post(@post_id, @bot_user_id, cancelled.title)
      | applied_tag_ids: [@cancelled_tag_id],
        archived?: true,
        locked?: true
    }

    test_pid = self()

    stub_no_other_posts()
    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, cancelled} end)
    expect(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, closed} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)

    expect(Bot.ForumPostsMock, :reopen_closed_post, fn @post_id ->
      send(test_pid, :reopened)
      :ok
    end)

    expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message ->
      send(test_pid, :card_redrawn)
      :ok
    end)

    expect(Bot.ForumPostsMock, :close_and_lock_post, fn @post_id ->
      send(test_pid, :closed_and_locked)
      :ok
    end)

    assert DrawEventPost.run(ports(), @event_id) == {:ok, :drawn}
    assert received_in_order(3) == [:reopened, :card_redrawn, :closed_and_locked]
  end

  # A moderator deleted the status card of a cancelled event's post, which
  # the run reopened to redraw it: the card can never be edited again, but
  # the post is still there, and must not stay open.
  test "closes and locks a cancelled event's post it reopened when Discord no longer has its status card" do
    cancelled =
      event(%{
        status: "cancelled",
        forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id}
      })

    closed = %{
      post(@post_id, @bot_user_id, cancelled.title)
      | applied_tag_ids: [@cancelled_tag_id],
        archived?: true,
        locked?: true
    }

    test_pid = self()

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, cancelled} end)
    expect(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, closed} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    expect(Bot.ForumPostsMock, :reopen_closed_post, fn @post_id -> :ok end)

    expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message ->
      {:error, :unknown_message}
    end)

    expect(Bot.ForumPostsMock, :close_and_lock_post, fn @post_id ->
      send(test_pid, :closed_and_locked)
      :ok
    end)

    assert DrawEventPost.run(ports(), @event_id) == {:ok, {:post_gone, @post_id}}
    assert_received :closed_and_locked
  end

  # The run reopened a cancelled event's post to redraw it, and Discord
  # refused a step of the redraw for good: the run fails with that step,
  # but the post must not stay open.
  for {label, card_answer, retag_answer, expected_failure} <- [
        {"the status card's edit", {:error, :missing_permissions}, :ok,
         {:edit_status_card, :missing_permissions}},
        {"the retag", :ok, {:error, :missing_permissions}, {:edit_post, :missing_permissions}}
      ] do
    test "closes and locks a cancelled event's post it reopened when Discord refuses #{label}" do
      cancelled =
        event(%{
          status: "cancelled",
          forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id}
        })

      closed = %{post(@post_id, @bot_user_id, cancelled.title) | archived?: true, locked?: true}
      test_pid = self()

      expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, cancelled} end)
      expect(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, closed} end)
      stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
      expect(Bot.ForumPostsMock, :reopen_closed_post, fn @post_id -> :ok end)

      expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message ->
        unquote(card_answer)
      end)

      stub(Bot.ForumPostsMock, :edit_post, fn @post_id, _title, _tag_ids ->
        unquote(retag_answer)
      end)

      expect(Bot.ForumPostsMock, :close_and_lock_post, fn @post_id ->
        send(test_pid, :closed_and_locked)
        :ok
      end)

      assert DrawEventPost.run(ports(), @event_id) == {:error, unquote(expected_failure)}
      assert_received :closed_and_locked
    end
  end

  # A cancelled event's post can be open when the run reads it: an
  # earlier run's close failed, or a run that read the event before the
  # cancel reopened it. A run stopped before the redraw, here by a forum
  # with no Cancelled tag, still closes and locks it.
  test "closes and locks a cancelled event's open post when the run stops before redrawing it" do
    cancelled =
      event(%{
        status: "cancelled",
        forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id}
      })

    untagged_forum = %{forum() | available_tags: []}
    test_pid = self()

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, cancelled} end)

    expect(Bot.ForumPostsMock, :fetch_post, fn @post_id ->
      {:ok, post(@post_id, @bot_user_id, cancelled.title)}
    end)

    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, untagged_forum} end)

    expect(Bot.ForumPostsMock, :close_and_lock_post, fn @post_id ->
      send(test_pid, :closed_and_locked)
      :ok
    end)

    assert DrawEventPost.run(ports(), @event_id) == {:error, {:tag_missing, "Cancelled"}}
    assert_received :closed_and_locked
  end

  # A cancelled event's post left open is what the run must report, so a
  # close Discord refuses fails the run with the close's step, though the
  # redraw before it succeeded, and the post is not swept.
  test "fails with the close's step when Discord refuses for good to close a cancelled event's redrawn post" do
    cancelled =
      event(%{
        status: "cancelled",
        forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id}
      })

    refusal = :missing_permissions

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, cancelled} end)

    expect(Bot.ForumPostsMock, :fetch_post, fn @post_id ->
      {:ok, post(@post_id, @bot_user_id, cancelled.title)}
    end)

    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message -> :ok end)
    expect(Bot.ForumPostsMock, :edit_post, fn @post_id, _title, _tag_ids -> :ok end)
    expect(Bot.ForumPostsMock, :close_and_lock_post, fn @post_id -> {:error, refusal} end)
    expect(Bot.ForumPostsMock, :list_open_posts, 0, fn _guild_id, _forum_id -> {:ok, []} end)

    assert DrawEventPost.run(ports(), @event_id) == {:error, {:close_and_lock_post, refusal}}
  end

  # Discord failing for a moment on the close of a cancelled event's
  # redrawn post: the run runs again, whole, and its retry closes and
  # locks the post the first attempt left open.
  test "runs again when the close of a cancelled event's redrawn post fails for a moment, closing it" do
    cancelled =
      event(%{
        status: "cancelled",
        forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id}
      })

    open = %{post(@post_id, @bot_user_id, cancelled.title) | applied_tag_ids: [@cancelled_tag_id]}
    test_pid = self()

    stub_no_other_posts()
    expect(Bot.ServerMock, :get_event, 2, fn @event_id, nil -> {:ok, cancelled} end)
    expect(Bot.ForumPostsMock, :fetch_post, 2, fn @post_id -> {:ok, open} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    expect(Bot.ForumPostsMock, :edit_first_message, 2, fn @post_id, _message -> :ok end)

    expect(Bot.ForumPostsMock, :close_and_lock_post, fn @post_id ->
      {:error, {:discord_unavailable, :timeout}}
    end)

    expect(Bot.ForumPostsMock, :close_and_lock_post, fn @post_id ->
      send(test_pid, :closed_and_locked)
      :ok
    end)

    assert DrawEventPost.run(ports(), @event_id) == {:ok, :drawn}
    assert_received :closed_and_locked
  end

  # A run that read the event before the cancel (a second bot during an
  # overlapping deploy, a Refresh racing Yes, cancel it) finds the post
  # the cancel's run closed and locked, and reopens it to redraw it as
  # it read it. The event read again once it is done says it is
  # cancelled: the run draws it again, as cancelled, and closes and locks
  # it, however its first redraw went.
  for {label, stale_card_answer} <- [
        {"drawn", :ok},
        {"refused", {:error, :missing_permissions}}
      ] do
    test "draws again, then closes and locks, the post it reopened for an event cancelled since it read it, its first redraw #{label}" do
      stale =
        event(%{forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id}})

      cancelled = %{stale | status: "cancelled"}

      closed = %{
        post(@post_id, @bot_user_id, stale.title)
        | applied_tag_ids: [@cancelled_tag_id],
          archived?: true,
          locked?: true
      }

      reopened = %{closed | applied_tag_ids: [@scheduled_tag_id], archived?: false}
      expected_last_card = %{embed: StatusCard.card(cancelled)}
      test_pid = self()

      stub_no_other_posts()
      stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
      expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, stale} end)
      expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, cancelled} end)
      expect(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, closed} end)
      expect(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, reopened} end)
      expect(Bot.ForumPostsMock, :reopen_closed_post, fn @post_id -> :ok end)

      expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message ->
        unquote(stale_card_answer)
      end)

      expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, message ->
        send(test_pid, {:card_redrawn, message})
        :ok
      end)

      stub(Bot.ForumPostsMock, :edit_post, fn @post_id, _title, _tag_ids -> :ok end)

      expect(Bot.ForumPostsMock, :close_and_lock_post, fn @post_id ->
        send(test_pid, :closed_and_locked)
        :ok
      end)

      assert DrawEventPost.run(ports(), @event_id) == {:ok, :drawn}
      assert received_in_order(2) == [{:card_redrawn, expected_last_card}, :closed_and_locked]
    end
  end

  # A run that read the event before the cancel finds its post still
  # open, and its card edit lands after the cancel's run edited the card
  # and before that run closes the post: the post would end closed and
  # locked under the old status card. The event read again once the run
  # is done with the post says it is cancelled: the run draws it again,
  # as cancelled, which reopens the post the cancel's run closed and
  # closes and locks it again.
  test "draws again, then closes and locks, the open post it redrew for an event cancelled since it read it" do
    stale =
      event(%{forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id}})

    cancelled = %{stale | status: "cancelled"}
    open = post(@post_id, @bot_user_id, stale.title)

    closed_by_cancel = %{
      open
      | applied_tag_ids: [@cancelled_tag_id],
        archived?: true,
        locked?: true
    }

    expected_last_card = %{embed: StatusCard.card(cancelled)}
    test_pid = self()

    stub_no_other_posts()
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, stale} end)
    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, cancelled} end)
    expect(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, open} end)
    expect(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, closed_by_cancel} end)
    expect(Bot.ForumPostsMock, :reopen_closed_post, fn @post_id -> :ok end)
    expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message -> :ok end)

    expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, message ->
      send(test_pid, {:card_redrawn, message})
      :ok
    end)

    expect(Bot.ForumPostsMock, :close_and_lock_post, fn @post_id ->
      send(test_pid, :closed_and_locked)
      :ok
    end)

    assert DrawEventPost.run(ports(), @event_id) == {:ok, :drawn}
    assert received_in_order(2) == [{:card_redrawn, expected_last_card}, :closed_and_locked]
  end

  # The same race with the archiving: a run that read the event took
  # place redrew its open post after the archiving's run edited the card
  # and before that run closed it. The event read again is done: the run
  # draws it again, as done, which reopens the post the archiving's run
  # closed and closes and locks it again.
  test "draws again, then closes and locks, the open post it redrew for an event done since it read it" do
    stale =
      event(%{
        status: "took_place",
        forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id}
      })

    done = %{stale | status: "done"}
    open = post(@post_id, @bot_user_id, stale.title)

    closed_by_archiving = %{
      open
      | applied_tag_ids: [@done_tag_id],
        archived?: true,
        locked?: true
    }

    expected_last_card = %{embed: StatusCard.card(done)}
    test_pid = self()

    stub_no_other_posts()
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, stale} end)
    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, done} end)
    expect(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, open} end)
    expect(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, closed_by_archiving} end)
    expect(Bot.ForumPostsMock, :reopen_closed_post, fn @post_id -> :ok end)
    expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message -> :ok end)

    expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, message ->
      send(test_pid, {:card_redrawn, message})
      :ok
    end)

    expect(Bot.ForumPostsMock, :close_and_lock_post, fn @post_id ->
      send(test_pid, :closed_and_locked)
      :ok
    end)

    assert DrawEventPost.run(ports(), @event_id) == {:ok, :drawn}
    assert received_in_order(2) == [{:card_redrawn, expected_last_card}, :closed_and_locked]
  end

  # A Refresh that read the event with its poll open redraws its post after
  # the run that drew the change: the card would ask for votes the server
  # refuses, and a date set would be under the Picking a date tag, with no
  # later domain event sure to repair it. The event read again once the
  # run is done with the post tells, and the post is drawn as it is now.
  for {label, change, expected_tag_id} <- [
        {"whose date poll closed", :poll_closed, @picking_a_date_tag_id},
        {"whose date poll another replaced", :poll_replaced, @picking_a_date_tag_id},
        {"whose date was set", :date_set, @scheduled_tag_id}
      ] do
    test "draws again, as it is now, the post it redrew for an event #{label} since it read it" do
      stale = picking_a_date(date_poll())
      current = changed(stale, unquote(change))

      # With no tag, so that each drawing gives it its own.
      untagged = %{post(@post_id, @bot_user_id, stale.title) | applied_tag_ids: []}

      expected_last_drawing = [
        {:retagged, [@picking_a_date_tag_id]},
        {:card_redrawn, %{embed: StatusCard.card(current)}},
        {:retagged, [unquote(expected_tag_id)]}
      ]

      stub_redraws(self())
      expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, stale} end)
      expect(Bot.ServerMock, :get_event, 2, fn @event_id, nil -> {:ok, current} end)
      stub(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, untagged} end)

      assert DrawEventPost.run(ports(), @event_id) == {:ok, :drawn}
      assert [{:card_redrawn, _stale_card} | ^expected_last_drawing] = received_in_order(4)
    end
  end

  # An event that moves on during every drawing of its post would have one
  # run draw it for ever, until the handler timeout kills it: another
  # drawing starts only with an attempt's time left. The run then fails, so
  # a critical handler's domain event is retried, and a Refresh says so.
  test "stops drawing the post again, and fails, once the event moved on with less than an attempt's time left" do
    open = picking_a_date(date_poll())
    closed = changed(open, :poll_closed)

    tagged = %{
      post(@post_id, @bot_user_id, open.title)
      | applied_tag_ids: [@picking_a_date_tag_id]
    }

    {:ok, reads} = Agent.start_link(fn -> 0 end)

    # Each read of the event takes 400 ms by the run's clock, and finds the
    # poll open, then closed, then open again.
    short_of_time =
      ports(%{clock: fn -> Agent.get(reads, &(&1 * 400)) end, deadline: 1500, attempt_time: 500})

    stub_redraws(self())
    stub(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, tagged} end)

    expect(Bot.ServerMock, :get_event, 3, fn @event_id, nil ->
      read = Agent.get_and_update(reads, &{&1, &1 + 1})
      {:ok, if(rem(read, 2) == 0, do: open, else: closed)}
    end)

    assert DrawEventPost.run(short_of_time, @event_id) == {:error, :out_of_time}

    assert received_in_order(2) == [
             {:card_redrawn, %{embed: StatusCard.card(open)}},
             {:card_redrawn, %{embed: StatusCard.card(closed)}}
           ]
  end

  # The read after the reopen is what tells a run that the event was
  # cancelled since it first read it: refused for good, the run fails
  # with it, and the next run for the event repairs the post.
  test "fails with the read's step when the server refuses the read after it reopened the post" do
    published =
      event(%{forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id}})

    closed = %{post(@post_id, @bot_user_id, published.title) | archived?: true}
    reason = :rejected

    stub_no_other_posts()
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, published} end)
    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:error, reason} end)
    expect(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, closed} end)
    expect(Bot.ForumPostsMock, :reopen_closed_post, fn @post_id -> :ok end)
    expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message -> :ok end)

    assert DrawEventPost.run(ports(), @event_id) == {:error, {:read_event, reason}}
  end

  # The server away for a moment when the run reads the event after the
  # reopen: the run runs again, whole, reads the event cancelled since,
  # and so draws its post as cancelled and closes and locks it.
  test "runs again when the read after the reopen fails for a moment, closing the post of an event cancelled since" do
    published =
      event(%{forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id}})

    cancelled = %{published | status: "cancelled"}
    closed = %{post(@post_id, @bot_user_id, published.title) | archived?: true}
    test_pid = self()

    stub_no_other_posts()
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, published} end)
    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:error, :unavailable} end)
    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, cancelled} end)
    expect(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, closed} end)

    expect(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, %{closed | archived?: false}} end)

    expect(Bot.ForumPostsMock, :reopen_closed_post, fn @post_id -> :ok end)
    expect(Bot.ForumPostsMock, :edit_first_message, 2, fn @post_id, _message -> :ok end)
    stub(Bot.ForumPostsMock, :edit_post, fn @post_id, _title, _tag_ids -> :ok end)

    expect(Bot.ForumPostsMock, :close_and_lock_post, fn @post_id ->
      send(test_pid, :closed_and_locked)
      :ok
    end)

    assert DrawEventPost.run(ports(), @event_id) == {:ok, :drawn}
    assert_received :closed_and_locked
  end

  # An event retitled, or whose status moved on, since the post was drawn.
  for {label, post_title, post_tag_ids} <- [
        {"a title that changed", "Picnic", ["1578694137836731003"]},
        {"a tag that changed", "Picnic by the lake", ["1578694137836731001"]}
      ] do
    test "retitles and retags the post recorded when it has #{label}" do
      published =
        event(%{forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id}})

      recorded = %{
        post(@post_id, @bot_user_id, unquote(post_title))
        | applied_tag_ids: unquote(post_tag_ids)
      }

      stub_no_other_posts()
      expect(Bot.ServerMock, :get_event, 2, fn @event_id, nil -> {:ok, published} end)
      expect(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, recorded} end)
      stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
      expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message -> :ok end)

      expect(Bot.ForumPostsMock, :edit_post, fn @post_id,
                                                "Picnic by the lake",
                                                [@scheduled_tag_id] ->
        :ok
      end)

      assert DrawEventPost.run(ports(), @event_id) == {:ok, :drawn}
    end
  end

  # A moderator deleted the event's post. The reference is first writer
  # wins, so another post could never be recorded: none is created, and
  # the caller logs it. Replacing a deleted event post is a later decision.
  test "leaves a post recorded that Discord no longer has, creating none" do
    published =
      event(%{forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id}})

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, published} end)
    expect(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:error, :unknown_channel} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)

    expect(Bot.ForumPostsMock, :create_post, 0, fn _forum_id, _title, _tag_ids, _message ->
      {:ok, @post_id}
    end)

    assert DrawEventPost.run(ports(), @event_id) == {:ok, {:post_gone, @post_id}}
  end

  # A moderator deleted the post's first message, the status card, which
  # can then never be edited again.
  test "leaves a post recorded whose status card Discord no longer has" do
    published =
      event(%{forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id}})

    expect(Bot.ServerMock, :get_event, 2, fn @event_id, nil -> {:ok, published} end)

    expect(Bot.ForumPostsMock, :fetch_post, fn @post_id ->
      {:ok, post(@post_id, @bot_user_id, published.title)}
    end)

    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)

    expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message ->
      {:error, :unknown_message}
    end)

    assert DrawEventPost.run(ports(), @event_id) == {:ok, {:post_gone, @post_id}}
  end

  # Someone renamed or deleted the status's tag after /setup; the locked forum
  # requires a tag on every post, and /setup puts it back.
  test "fails, naming the tag, when the forum has no tag of the event's status, creating nothing" do
    published = event()
    untagged_forum = %{forum() | available_tags: []}

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, published} end)
    expect(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, untagged_forum} end)
    expect(Bot.ForumPostsMock, :list_open_posts, fn @guild_id, @forum_id -> {:ok, []} end)
    expect(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)

    expect(Bot.ForumPostsMock, :create_post, 0, fn _forum_id, _title, _tag_ids, _message ->
      {:ok, @post_id}
    end)

    assert DrawEventPost.run(ports(), @event_id) == {:error, {:tag_missing, "Scheduled"}}
  end

  test "fails, naming the tag, when the forum has no tag of the event's status for the post recorded" do
    published =
      event(%{forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id}})

    untagged_forum = %{forum() | available_tags: []}

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, published} end)

    expect(Bot.ForumPostsMock, :fetch_post, fn @post_id ->
      {:ok, post(@post_id, @bot_user_id, published.title)}
    end)

    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, untagged_forum} end)
    stub(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message -> :ok end)
    expect(Bot.ForumPostsMock, :edit_post, 0, fn _post_id, _title, _tag_ids -> :ok end)

    assert DrawEventPost.run(ports(), @event_id) == {:error, {:tag_missing, "Scheduled"}}
  end

  # Two bots running at once during an overlapping deploy each created a
  # post; the server kept the one recorded first. The loser redraws the
  # winner, then its sweep deletes the post it created, so the forum ends
  # with one.
  test "deletes the post it created when another was recorded first, and redraws the one recorded" do
    published = event()
    winner_id = "1578694137836750009"
    won = event(%{forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: winner_id}})

    both = [
      post(@post_id, @bot_user_id, published.title),
      post(winner_id, @bot_user_id, published.title)
    ]

    test_pid = self()

    expect(Bot.ServerMock, :get_event, 3, fn @event_id, nil ->
      if Process.put(:read_once?, true), do: {:ok, won}, else: {:ok, published}
    end)

    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)

    expect(Bot.ForumPostsMock, :list_open_posts, 2, fn @guild_id, @forum_id ->
      if Process.put(:listed_once?, true), do: {:ok, both}, else: {:ok, []}
    end)

    expect(Bot.ForumPostsMock, :list_recent_closed_posts, 2, fn @forum_id -> {:ok, []} end)

    stub(Bot.ForumPostsMock, :fetch_first_message, fn _post_id ->
      {:ok, %{footer: StatusCard.post_marker(@event_id)}}
    end)

    expect(Bot.ForumPostsMock, :create_post, fn _forum_id, _title, _tag_ids, _message ->
      {:ok, @post_id}
    end)

    expect(Bot.ServerMock, :record_forum_post, fn @event_id, @post_id -> {:error, :conflict} end)

    expect(Bot.ForumPostsMock, :delete_post, fn @post_id ->
      send(test_pid, {:deleted, @post_id})
      :ok
    end)

    expect(Bot.ForumPostsMock, :fetch_post, fn ^winner_id ->
      {:ok, post(winner_id, @bot_user_id, published.title)}
    end)

    expect(Bot.ForumPostsMock, :edit_first_message, fn ^winner_id, _message ->
      send(test_pid, {:redrawn, winner_id})
      :ok
    end)

    assert DrawEventPost.run(ports(), @event_id) == {:ok, :drawn}
    assert received_in_order(2) == [{:redrawn, winner_id}, {:deleted, @post_id}]
  end

  # A run created a post and was killed before recording it; meanwhile
  # another run, which listed the forum before that post existed, created
  # and recorded its own. This run finds the first by its marker, loses
  # the record, and deletes it: a post the bot owns, titled as the event
  # and carrying its marker, other than the one recorded, is a duplicate.
  test "deletes a marked post of the bot's it found when another was recorded first, and redraws the one recorded" do
    published = event()
    found_id = "1578694137836750005"
    winner_id = "1578694137836750009"
    won = event(%{forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: winner_id}})
    test_pid = self()

    expect(Bot.ServerMock, :get_event, 3, fn @event_id, nil ->
      if Process.put(:read_once?, true), do: {:ok, won}, else: {:ok, published}
    end)

    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)

    expect(Bot.ForumPostsMock, :list_open_posts, 2, fn @guild_id, @forum_id ->
      if Process.put(:listed_once?, true),
        do:
          {:ok,
           [
             post(found_id, @bot_user_id, published.title),
             post(winner_id, @bot_user_id, published.title)
           ]},
        else: {:ok, [post(found_id, @bot_user_id, published.title)]}
    end)

    expect(Bot.ForumPostsMock, :list_recent_closed_posts, 2, fn @forum_id -> {:ok, []} end)

    stub(Bot.ForumPostsMock, :fetch_first_message, fn _post_id ->
      {:ok, %{footer: StatusCard.post_marker(@event_id)}}
    end)

    expect(Bot.ServerMock, :record_forum_post, fn @event_id, ^found_id -> {:error, :conflict} end)

    expect(Bot.ForumPostsMock, :fetch_post, fn ^winner_id ->
      {:ok, post(winner_id, @bot_user_id, published.title)}
    end)

    expect(Bot.ForumPostsMock, :edit_first_message, fn ^winner_id, _message ->
      send(test_pid, {:redrawn, winner_id})
      :ok
    end)

    expect(Bot.ForumPostsMock, :delete_post, fn ^found_id ->
      send(test_pid, {:deleted, found_id})
      :ok
    end)

    assert DrawEventPost.run(ports(), @event_id) == {:ok, :drawn}
    assert received_in_order(2) == [{:redrawn, winner_id}, {:deleted, found_id}]
  end

  # The loser of the record could not delete its post (a permission
  # missing for a while, or Discord failing): the run still redraws the
  # winner and says what it left; the next run for the event sweeps again
  # and removes it.
  test "reports a duplicate it could not delete, and a later run deletes it" do
    published = event()
    winner_id = "1578694137836750009"
    won = event(%{forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: winner_id}})
    winner = post(winner_id, @bot_user_id, published.title)

    {:ok, discord} =
      Agent.start_link(fn -> %{posts: [winner], recorded: winner_id, deletes_refused: 1} end)

    read = fn -> if Process.put(:read_once?, true), do: {:ok, won}, else: {:ok, published} end
    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> read.() end)
    stub(Bot.ServerMock, :record_forum_post, fn @event_id, @post_id -> {:error, :conflict} end)
    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)

    stub(Bot.ForumPostsMock, :list_open_posts, fn @guild_id, @forum_id ->
      if Process.put(:listed_once?, true),
        do: {:ok, Agent.get(discord, & &1.posts)},
        else: {:ok, []}
    end)

    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)

    stub(Bot.ForumPostsMock, :fetch_first_message, fn _post_id ->
      {:ok, %{footer: StatusCard.post_marker(@event_id)}}
    end)

    stub(Bot.ForumPostsMock, :create_post, fn _forum_id, title, _tag_ids, _message ->
      Agent.update(discord, &%{&1 | posts: &1.posts ++ [post(@post_id, @bot_user_id, title)]})
      {:ok, @post_id}
    end)

    stub(Bot.ForumPostsMock, :fetch_post, fn ^winner_id -> {:ok, winner} end)
    stub(Bot.ForumPostsMock, :edit_first_message, fn ^winner_id, _message -> :ok end)

    stub(Bot.ForumPostsMock, :delete_post, fn post_id ->
      Agent.get_and_update(discord, fn
        %{deletes_refused: 1} = state ->
          {{:error, :missing_permissions}, %{state | deletes_refused: 0}}

        state ->
          {:ok, %{state | posts: Enum.reject(state.posts, &(&1.id == post_id))}}
      end)
    end)

    first = DrawEventPost.run(ports(), @event_id)
    later = DrawEventPost.run(ports(), @event_id)

    assert {first, later, Enum.map(Agent.get(discord, & &1.posts), & &1.id)} ==
             {{:ok, {:duplicates_left, [{@post_id, :missing_permissions}]}}, {:ok, :drawn},
              [winner_id]}
  end

  # Two bots during an overlapping deploy handle the same EventPublished at
  # once: both look in the forum before either creates, so both create a
  # post; the server records the first, and the other run deletes its own
  # and redraws the winner. The forum ends with the one post recorded.
  test "two runs at once for one event end with one post, the one recorded" do
    published = event()
    {:ok, discord} = Agent.start_link(fn -> %{posts: [], recorded: nil, next: 1} end)
    test_pid = self()

    stub(Bot.ServerMock, :get_event, fn @event_id, nil ->
      recorded = Agent.get(discord, & &1.recorded)

      {:ok,
       %{published | forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: recorded}}}
    end)

    stub(Bot.ServerMock, :record_forum_post, fn @event_id, post_id ->
      Agent.get_and_update(discord, fn
        %{recorded: nil} = state -> {{:ok, published}, %{state | recorded: post_id}}
        %{recorded: ^post_id} = state -> {{:ok, published}, state}
        state -> {{:error, :conflict}, state}
      end)
    end)

    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)

    stub(Bot.ForumPostsMock, :list_open_posts, fn @guild_id, @forum_id ->
      {:ok, Agent.get(discord, & &1.posts)}
    end)

    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)

    # Discord answers that a post another run deleted is gone.
    stub(Bot.ForumPostsMock, :fetch_first_message, fn post_id ->
      if Enum.any?(Agent.get(discord, & &1.posts), &(&1.id == post_id)),
        do: {:ok, %{footer: StatusCard.post_marker(@event_id)}},
        else: {:error, :unknown_channel}
    end)

    # Each run, once it asks to create its post, waits until both have, so
    # neither post shows in the forum before both runs looked.
    stub(Bot.ForumPostsMock, :create_post, fn _forum_id, title, _tag_ids, _message ->
      send(test_pid, {:created, self()})

      receive do
        :go -> :ok
      end

      post_id =
        Agent.get_and_update(discord, fn state ->
          post_id = Integer.to_string(1_578_694_137_836_750_100 + state.next)
          post = post(post_id, @bot_user_id, title)
          {post_id, %{state | posts: [post | state.posts], next: state.next + 1}}
        end)

      {:ok, post_id}
    end)

    stub(Bot.ForumPostsMock, :delete_post, fn post_id ->
      Agent.get_and_update(discord, fn state ->
        if Enum.any?(state.posts, &(&1.id == post_id)),
          do: {:ok, %{state | posts: Enum.reject(state.posts, &(&1.id == post_id))}},
          else: {{:error, :unknown_channel}, state}
      end)
    end)

    stub(Bot.ForumPostsMock, :fetch_post, fn post_id ->
      case Enum.find(Agent.get(discord, & &1.posts), &(&1.id == post_id)) do
        nil -> {:error, :unknown_channel}
        post -> {:ok, post}
      end
    end)

    stub(Bot.ForumPostsMock, :edit_first_message, fn _post_id, _message -> :ok end)

    runs = for _bot <- 1..2, do: Task.async(fn -> DrawEventPost.run(ports(), @event_id) end)
    assert_receive {:created, first}
    assert_receive {:created, second}
    for run <- [first, second], do: send(run, :go)
    results = Task.await_many(runs)

    %{posts: posts, recorded: recorded} = Agent.get(discord, & &1)
    assert {results, Enum.map(posts, & &1.id)} == {[{:ok, :drawn}, {:ok, :drawn}], [recorded]}
  end

  # The EventPublished handler and a Refresh, or two bots of an
  # overlapping deploy, both reach the recorded post and sweep at once.
  # One deletes the duplicate after the other listed the forum but before
  # it read the duplicate's first message: Discord answers that the post
  # is gone, so it carries no marker, and both runs end with the post
  # drawn.
  test "two runs sweeping at once both end drawn when one deletes a duplicate the other has yet to read" do
    duplicate_id = "1578694137836750002"
    {first, second} = sweeping_runs_released_one_after_the_other(duplicate_id, :list)

    assert {first, second} == {{:ok, :drawn}, {:ok, :drawn}}
  end

  # Both runs read the duplicate's marker before either deleted it: the
  # second delete finds it gone, which is what it wanted, not a duplicate
  # left.
  test "two runs sweeping at once both end drawn when both delete the same duplicate" do
    duplicate_id = "1578694137836750002"
    {first, second} = sweeping_runs_released_one_after_the_other(duplicate_id, :delete)

    assert {first, second} == {{:ok, :drawn}, {:ok, :drawn}}
  end

  # Every step is idempotent, so a run a passing failure stopped (the
  # server away, failing or limiting the bot) is run again once, whole.
  test "runs again once when the server could not be reached" do
    expect(Bot.ServerMock, :get_event, 2, fn @event_id, nil ->
      if Process.put(:read_once?, true), do: {:error, :not_found}, else: {:error, :unavailable}
    end)

    assert DrawEventPost.run(ports(), @event_id) == {:ok, :not_published}
  end

  test "runs again once when Discord failed for a moment" do
    published = event()

    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, published} end)
    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    stub(Bot.ForumPostsMock, :list_open_posts, fn @guild_id, @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)

    expect(Bot.ForumPostsMock, :create_post, 2, fn _forum_id, _title, _tag_ids, _message ->
      if Process.put(:created_once?, true),
        do: {:ok, @post_id},
        else: {:error, {:discord_unavailable, :timeout}}
    end)

    expect(Bot.ServerMock, :record_forum_post, fn @event_id, @post_id -> {:ok, published} end)

    assert DrawEventPost.run(ports(), @event_id) == {:ok, :drawn}
  end

  # The first attempt created the post and the server failed for a moment
  # when asked to record it. The retry does not look in the forum again:
  # the run knows what it found there and the post it created, and records
  # that post. The forum is listed twice in the run, once to look and once
  # to sweep.
  test "records on its retry the post it created, without looking in the forum again" do
    published = event()

    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, published} end)
    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    expect(Bot.ForumPostsMock, :list_open_posts, 2, fn @guild_id, @forum_id -> {:ok, []} end)
    expect(Bot.ForumPostsMock, :list_recent_closed_posts, 2, fn @forum_id -> {:ok, []} end)

    expect(Bot.ForumPostsMock, :create_post, fn _forum_id, _title, _tag_ids, _message ->
      {:ok, @post_id}
    end)

    expect(Bot.ServerMock, :record_forum_post, 2, fn @event_id, @post_id ->
      if Process.put(:recorded_once?, true), do: {:ok, published}, else: {:error, :unavailable}
    end)

    assert DrawEventPost.run(ports(), @event_id) == {:ok, :drawn}
  end

  # The run must end before the stream's handler timeout kills it, which
  # could stop it between creating a post and recording it. A retry that
  # could not finish in the time left is not started: the next run for the
  # event, or a Refresh, draws the post.
  test "does not run again when too little time is left before its deadline for another attempt" do
    short_of_time =
      ports(%{
        retry_delay: 600,
        deadline: System.monotonic_time(:millisecond) + 1000,
        attempt_time: 500
      })

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:error, :unavailable} end)

    assert DrawEventPost.run(short_of_time, @event_id) ==
             {:error, {:no_time_to_retry, {:read_event, :unavailable}}}
  end

  # A run that starts with less than an attempt's time left (a Refresh
  # repair or a handler that waited long on the server first) touches
  # nothing it could leave half done.
  test "starts no attempt when less than an attempt's time is left before its deadline" do
    out_of_time = ports(%{deadline: System.monotonic_time(:millisecond), attempt_time: 500})

    expect(Bot.ServerMock, :get_event, 0, fn @event_id, nil -> {:error, :unavailable} end)

    assert DrawEventPost.run(out_of_time, @event_id) == {:error, :out_of_time}
  end

  # Each read of a first message can be slow (Nostrum waits out Discord's
  # rate limits), and a run killed between creating a post and recording
  # it leaves a post only the next run finds: a read starts only with an
  # attempt's time left, and a run that ran out of it while looking
  # creates nothing. The next run for the event looks again.
  test "stops reading first messages and creates nothing once less than an attempt's time is left" do
    published = event()
    title = StatusCard.post_title(published)
    slow_id = "1578694137836750002"
    unread_id = "1578694137836750003"
    slow_read = 600

    short_of_time =
      ports(%{deadline: System.monotonic_time(:millisecond) + 1000, attempt_time: 500})

    candidates = [post(slow_id, @bot_user_id, title), post(unread_id, @bot_user_id, title)]

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, published} end)
    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumPostsMock, :list_open_posts, fn @guild_id, @forum_id -> {:ok, candidates} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)

    # Discord slow to answer, as when Nostrum waits out a rate limit.
    expect(Bot.ForumPostsMock, :fetch_first_message, fn ^slow_id ->
      Process.sleep(slow_read)
      {:ok, %{footer: nil}}
    end)

    expect(Bot.ForumPostsMock, :create_post, 0, fn _forum_id, _title, _tag_ids, _message ->
      {:ok, @post_id}
    end)

    assert DrawEventPost.run(short_of_time, @event_id) == {:error, :out_of_time}
  end

  # A sweep that runs out of time stops reading: the post is drawn, and
  # the next run for the event sweeps again.
  test "stops sweeping once less than an attempt's time is left, the post drawn" do
    published =
      event(%{forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id}})

    slow_id = "1578694137836750002"
    unread_id = "1578694137836750003"
    slow_read = 600

    short_of_time =
      ports(%{deadline: System.monotonic_time(:millisecond) + 1000, attempt_time: 500})

    candidates = [
      post(slow_id, @bot_user_id, published.title),
      post(unread_id, @bot_user_id, published.title)
    ]

    expect(Bot.ServerMock, :get_event, 2, fn @event_id, nil -> {:ok, published} end)

    expect(Bot.ForumPostsMock, :fetch_post, fn @post_id ->
      {:ok, post(@post_id, @bot_user_id, published.title)}
    end)

    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    stub(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message -> :ok end)
    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumPostsMock, :list_open_posts, fn @guild_id, @forum_id -> {:ok, candidates} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)

    # Discord slow to answer, as when Nostrum waits out a rate limit.
    expect(Bot.ForumPostsMock, :fetch_first_message, fn ^slow_id ->
      Process.sleep(slow_read)
      {:ok, %{footer: StatusCard.post_marker(@event_id)}}
    end)

    expect(Bot.ForumPostsMock, :delete_post, 0, fn _post_id -> :ok end)

    assert DrawEventPost.run(short_of_time, @event_id) ==
             {:ok, {:sweep_stopped, :out_of_time}}
  end

  # Retried once only: a failure that lasts ends the run, with its step.
  test "fails with the step and why when the failure lasts past the one retry" do
    expect(Bot.ServerMock, :get_event, 2, fn @event_id, nil -> {:error, :unavailable} end)

    assert DrawEventPost.run(ports(), @event_id) == {:error, {:read_event, :unavailable}}
  end

  # A permission the bot lacks will be lacking a moment later too.
  test "fails at once, with the step and why, when Discord refuses for good" do
    published = event()

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, published} end)
    expect(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    expect(Bot.ForumPostsMock, :list_open_posts, fn @guild_id, @forum_id -> {:ok, []} end)
    expect(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)

    expect(Bot.ForumPostsMock, :create_post, fn _forum_id, _title, _tag_ids, _message ->
      {:error, :missing_permissions}
    end)

    assert DrawEventPost.run(ports(), @event_id) == {:error, {:create_post, :missing_permissions}}
  end

  # The design gives Took place no tag, and a locked forum requires one on
  # every post: an event that took place before its post was created (its
  # handler kept failing meanwhile, or a Janus admin dismissed it) cannot
  # get one.
  test "fails, creating nothing, for an event whose status has no tag and that has no post" do
    took_place = event(%{status: "took_place"})

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, took_place} end)
    expect(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    expect(Bot.ForumPostsMock, :list_open_posts, fn @guild_id, @forum_id -> {:ok, []} end)
    expect(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)

    expect(Bot.ForumPostsMock, :create_post, 0, fn _forum_id, _title, _tag_ids, _message ->
      {:ok, @post_id}
    end)

    assert DrawEventPost.run(ports(), @event_id) == {:error, {:no_status_tag, "took_place"}}
  end

  # The design gives Took place no tag: its post keeps the one it has.
  test "keeps the tag of the post recorded while the event took place" do
    took_place =
      event(%{
        status: "took_place",
        forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id}
      })

    stub_no_other_posts()
    expect(Bot.ServerMock, :get_event, 2, fn @event_id, nil -> {:ok, took_place} end)

    expect(Bot.ForumPostsMock, :fetch_post, fn @post_id ->
      {:ok, post(@post_id, @bot_user_id, took_place.title)}
    end)

    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message -> :ok end)
    expect(Bot.ForumPostsMock, :edit_post, 0, fn _post_id, _title, _tag_ids -> :ok end)

    assert DrawEventPost.run(ports(), @event_id) == {:ok, :drawn}
  end

  # Two runs for an event whose post is recorded, in a forum that also
  # holds a duplicate of the bot's carrying the event's marker. Each run
  # waits at `gate` (`:list`, once it listed the forum, or `:delete`, once
  # it is about to delete the duplicate) until the test lets it go: the
  # first to arrive runs to its end before the other goes on. Discord
  # answers that a post is gone once a run deleted it. Gives both runs'
  # results, in the order they were let go.
  defp sweeping_runs_released_one_after_the_other(duplicate_id, gate) do
    published =
      event(%{forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id}})

    recorded = post(@post_id, @bot_user_id, published.title)
    duplicate = post(duplicate_id, @bot_user_id, published.title)
    {:ok, discord} = Agent.start_link(fn -> [recorded, duplicate] end)
    test_pid = self()

    wait_at = fn
      ^gate -> wait_for_go(test_pid)
      _step -> :ok
    end

    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, published} end)
    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    stub(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, recorded} end)
    stub(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message -> :ok end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)

    stub(Bot.ForumPostsMock, :list_open_posts, fn @guild_id, @forum_id ->
      listed = Agent.get(discord, & &1)
      wait_at.(:list)
      {:ok, listed}
    end)

    stub(Bot.ForumPostsMock, :fetch_first_message, fn post_id ->
      if Enum.any?(Agent.get(discord, & &1), &(&1.id == post_id)),
        do: {:ok, %{footer: StatusCard.post_marker(@event_id)}},
        else: {:error, :unknown_channel}
    end)

    stub(Bot.ForumPostsMock, :delete_post, fn post_id ->
      wait_at.(:delete)

      Agent.get_and_update(discord, &deleted_from(&1, post_id))
    end)

    runs = for _run <- 1..2, do: Task.async(fn -> DrawEventPost.run(ports(), @event_id) end)
    assert_receive {:waiting, first_pid}
    assert_receive {:waiting, second_pid}
    [first_run] = Enum.filter(runs, &(&1.pid == first_pid))
    [second_run] = Enum.filter(runs, &(&1.pid == second_pid))
    send(first_pid, :go)
    first = Task.await(first_run)
    send(second_pid, :go)
    {first, Task.await(second_run)}
  end

  # Discord's answer to deleting the post `post_id` from `posts`, and the
  # posts left: one already gone is unknown.
  defp deleted_from(posts, post_id) do
    if Enum.any?(posts, &(&1.id == post_id)),
      do: {:ok, Enum.reject(posts, &(&1.id == post_id))},
      else: {{:error, :unknown_channel}, posts}
  end

  # Tells the test this run is waiting, and waits until it lets it go.
  defp wait_for_go(test_pid) do
    send(test_pid, {:waiting, self()})

    receive do
      :go -> :ok
    end
  end

  # The ports a run takes, the mocks, no wait before its one retry and a
  # deadline a minute away, with `changes`.
  defp ports(changes \\ %{}) do
    Map.merge(
      %{
        server: Bot.ServerMock,
        forums: Bot.ForumsMock,
        posts: Bot.ForumPostsMock,
        retry_delay: 0,
        deadline: System.monotonic_time(:millisecond) + 60_000,
        attempt_time: 0
      },
      changes
    )
  end

  # The forum holds no other post of the bot's titled as the event, so the
  # sweep after a post recorded is redrawn deletes nothing.
  defp stub_no_other_posts do
    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumPostsMock, :list_open_posts, fn @guild_id, @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)
  end

  # The post's redraws, each told to `test_pid`, in a forum that holds no
  # other post of the event.
  defp stub_redraws(test_pid) do
    stub_no_other_posts()
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)

    stub(Bot.ForumPostsMock, :edit_first_message, fn @post_id, message ->
      send(test_pid, {:card_redrawn, message})
      :ok
    end)

    stub(Bot.ForumPostsMock, :edit_post, fn @post_id, _title, tag_ids ->
      send(test_pid, {:retagged, tag_ids})
      :ok
    end)
  end

  # An event picking a date with `poll` as its current date poll, its post
  # recorded.
  defp picking_a_date(poll),
    do:
      event(%{
        status: "picking_a_date",
        mode: :call_for_interest,
        schedule: nil,
        date_poll: poll,
        forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id}
      })

  defp changed(event, :poll_closed), do: %{event | date_poll: %{date_poll() | status: "closed"}}

  defp changed(event, :poll_replaced),
    do: %{
      event
      | date_poll: %{date_poll() | date_poll_id: "0193f1a2-7b3c-7def-8123-456789abcd09"}
    }

  defp changed(event, :date_set),
    do: %{event | status: "scheduled", schedule: event().schedule, date_poll: nil}

  # An open date poll, as the server gives it with its event.
  defp date_poll do
    %DatePoll{
      date_poll_id: "0193f1a2-7b3c-7def-8123-456789abcd01",
      status: "open",
      deadline_at: ~U[2026-12-09 16:00:00Z],
      duration_minutes: 180,
      time_zone: "Europe/Paris",
      bump_every_day: false,
      options: [
        %{
          option_id: "0193f1a2-7b3c-7def-8123-456789abcd02",
          starts_at: ~U[2026-12-12 18:00:00Z],
          yes_count: 1,
          if_needed_count: 0
        }
      ],
      leader: {:clear_leader, "0193f1a2-7b3c-7def-8123-456789abcd02"}
    }
  end

  defp event(changes \\ %{}) do
    struct!(
      %Event{
        event_id: @event_id,
        title: "Picnic by the lake",
        description: "Bring something to share.",
        status: "scheduled",
        mode: :fixed_date,
        schedule: %EventSchedule{
          starts_at: ~U[2026-12-12 18:00:00Z],
          ends_at: ~U[2026-12-12 21:00:00Z],
          time_zone: "Europe/Paris",
          duration_minutes: 180
        },
        discord_server_id: @guild_id,
        forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: nil},
        organizers: [
          %EventOrganizer{
            person_id: "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f",
            display_name: "Ada",
            discord_user_id: "80351110224678912"
          }
        ]
      },
      changes
    )
  end

  # An open post of the forum, with the Scheduled tag.
  defp post(id, owner_id, name) do
    %ForumPost{
      id: id,
      owner_id: owner_id,
      name: name,
      applied_tag_ids: [@scheduled_tag_id],
      flags: 0,
      archived?: false,
      locked?: false
    }
  end

  defp forum do
    %Forum{
      id: @forum_id,
      guild_id: @guild_id,
      permission_overwrites: [],
      available_tags: [
        %ForumTag{
          id: @picking_a_date_tag_id,
          name: "Picking a date",
          moderated: true,
          emoji_id: nil,
          emoji_name: nil
        },
        %ForumTag{
          id: @scheduled_tag_id,
          name: "Scheduled",
          moderated: true,
          emoji_id: nil,
          emoji_name: nil
        },
        %ForumTag{
          id: @done_tag_id,
          name: "Done",
          moderated: true,
          emoji_id: nil,
          emoji_name: nil
        },
        %ForumTag{
          id: @cancelled_tag_id,
          name: "Cancelled",
          moderated: true,
          emoji_id: nil,
          emoji_name: nil
        }
      ],
      flags: 16
    }
  end
end
