defmodule Bot.Discord.Infrastructure.EventPostsTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog
  import Mox

  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventForumPost
  alias Bot.Discord.Domain.Forum
  alias Bot.Discord.Domain.ForumPost
  alias Bot.Discord.Domain.ForumTag
  alias Bot.Discord.Domain.StatusCard
  alias Bot.Discord.Infrastructure.EventPosts

  setup :set_mox_private
  setup :verify_on_exit!

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @forum_id "1578694137836732426"
  @post_id "1578694137836750001"

  # Nothing more can be done for a post a moderator deleted: the reference
  # is first writer wins. The log says so, naming the event and the post.
  test "logs a warning naming the event and the post when the post recorded is gone from Discord" do
    published = %Event{
      event_id: @event_id,
      title: "Picnic by the lake",
      description: "",
      status: "scheduled",
      mode: :call_for_interest,
      schedule: nil,
      discord_server_id: "1100000000000000001",
      forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id}
    }

    expected_line =
      "[warning] The forum post #{@post_id} of event #{@event_id} is gone from Discord"

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, published} end)
    expect(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:error, :unknown_channel} end)

    {result, log} = with_log(fn -> EventPosts.draw(@event_id) end)

    assert {result, log =~ expected_line} == {:ok, true}
  end

  # A drawing the follow hands over is logged as any other: here the
  # follow finds a cancelled event's post open, and the drawing that would
  # close it finds it deleted since.
  test "logs a warning naming the event and the post when a drawing a follow runs finds the post gone" do
    cancelled = %Event{
      event_id: @event_id,
      title: "Picnic by the lake",
      description: "",
      status: "cancelled",
      mode: :call_for_interest,
      schedule: nil,
      discord_server_id: "1100000000000000001",
      forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id}
    }

    open_post = %ForumPost{
      id: @post_id,
      owner_id: "1578564390074974320",
      name: "Picnic by the lake",
      applied_tag_ids: [],
      flags: 0,
      archived?: false,
      locked?: true
    }

    person_id = "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e10"

    expected_line =
      "[warning] The forum post #{@post_id} of event #{@event_id} is gone from Discord"

    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, cancelled} end)
    expect(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, open_post} end)
    expect(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:error, :unknown_channel} end)

    {result, log} = with_log(fn -> EventPosts.follow(@event_id, person_id) end)

    assert {result, log =~ expected_line} == {{:ok, :cancelled}, true}
  end

  # A status card update after a change to the roster meets a deleted
  # post as the drawing of the post does, and the log says the same.
  test "logs a warning naming the event and the post when the status card it updates is gone from Discord" do
    published = %Event{
      event_id: @event_id,
      title: "Picnic by the lake",
      description: "",
      status: "scheduled",
      mode: :call_for_interest,
      schedule: nil,
      discord_server_id: "1100000000000000001",
      forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id}
    }

    expected_line =
      "[warning] The forum post #{@post_id} of event #{@event_id} is gone from Discord"

    expect(Bot.ServerMock, :get_event, 2, fn @event_id, nil -> {:ok, published} end)

    expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message ->
      {:error, :unknown_channel}
    end)

    {{result, _spent}, log} = with_log(fn -> EventPosts.update_status_card(@event_id, :draw) end)

    assert {result, log =~ expected_line} == {:ok, true}
  end

  # The status card edits charge a redraw's requests to their budget: a
  # post Discord closed for quiet costs the refused edit, the reopen and
  # the edit again. Server calls are no Discord requests.
  test "reports the Discord requests a status card update made, the reopen of a closed post included" do
    published = %Event{
      event_id: @event_id,
      title: "Picnic by the lake",
      description: "",
      status: "scheduled",
      mode: :call_for_interest,
      schedule: nil,
      discord_server_id: "1100000000000000001",
      forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id}
    }

    expected_requests = 3

    # Read again once the card is edited, which is no Discord request.
    expect(Bot.ServerMock, :get_event, 2, fn @event_id, nil -> {:ok, published} end)

    expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message ->
      {:error, :post_closed}
    end)

    expect(Bot.ForumPostsMock, :reopen_closed_post, fn @post_id -> :ok end)
    expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message -> :ok end)

    {result, %{requests: requests}} = EventPosts.update_status_card(@event_id, :draw)

    assert {result, requests} == {:ok, expected_requests}
  end

  # A failure that may pass runs the update once more, in the same
  # process: the budget is charged the requests of both attempts.
  test "reports the Discord requests of both attempts of a status card update run again" do
    published = %Event{
      event_id: @event_id,
      title: "Picnic by the lake",
      description: "",
      status: "scheduled",
      mode: :call_for_interest,
      schedule: nil,
      discord_server_id: "1100000000000000001",
      forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id}
    }

    passing_failure = {:discord_unavailable, :timeout}
    expected_requests = 2

    expect(Bot.ServerMock, :get_event, 4, fn @event_id, nil -> {:ok, published} end)

    expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message ->
      {:error, passing_failure}
    end)

    expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message -> :ok end)

    {result, %{requests: requests}} = EventPosts.update_status_card(@event_id, :draw)

    assert {result, requests} == {:ok, expected_requests}
  end

  # The redraw's task outlives no update, but a process that runs one and
  # catches its crash must find nothing of it left behind.
  test "leaves nothing in the process dictionary when a status card update raises" do
    keys_before = Process.get_keys()

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> raise ArgumentError end)

    assert_raise ArgumentError, fn -> EventPosts.update_status_card(@event_id, :draw) end
    assert Process.get_keys() == keys_before
  end

  # The status card edits share their budget fairly across Discord
  # servers, and learn a card's Discord server from its redraw, which
  # reads the event.
  test "reports the Discord server of the event a status card update read" do
    discord_server_id = "1100000000000000007"

    published = %Event{
      event_id: @event_id,
      title: "Picnic by the lake",
      description: "",
      status: "scheduled",
      mode: :call_for_interest,
      schedule: nil,
      discord_server_id: discord_server_id,
      forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id}
    }

    expect(Bot.ServerMock, :get_event, 2, fn @event_id, nil -> {:ok, published} end)
    expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message -> :ok end)

    {result, spent} = EventPosts.update_status_card(@event_id, :draw)

    assert {result, spent[:discord_server_id]} == {:ok, discord_server_id}
  end

  # An event with no post recorded has its whole post drawn: the forum
  # listed to look for it, read, the post created and the forum listed
  # again to sweep. The bot's own user ID comes from Nostrum's cache, no
  # request.
  test "reports the Discord requests of drawing the whole post when a status card update finds none recorded" do
    unrecorded = %Event{
      event_id: @event_id,
      title: "Picnic by the lake",
      description: "",
      status: "scheduled",
      mode: :call_for_interest,
      schedule: nil,
      discord_server_id: "1100000000000000001",
      forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: nil}
    }

    forum = %Forum{
      id: @forum_id,
      guild_id: "1100000000000000001",
      permission_overwrites: [],
      available_tags: [
        %ForumTag{
          id: "1578694137836731003",
          name: "Scheduled",
          moderated: true,
          emoji_id: nil,
          emoji_name: nil
        }
      ],
      flags: 16
    }

    expected_requests = 6

    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, unrecorded} end)
    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, "1578564390074974320"} end)
    expect(Bot.ForumPostsMock, :list_open_posts, 2, fn _guild_id, @forum_id -> {:ok, []} end)
    expect(Bot.ForumPostsMock, :list_recent_closed_posts, 2, fn @forum_id -> {:ok, []} end)
    expect(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum} end)

    expect(Bot.ForumPostsMock, :create_post, fn @forum_id, _title, _tag_ids, _message ->
      {:ok, @post_id}
    end)

    expect(Bot.ServerMock, :record_forum_post, fn @event_id, @post_id -> {:ok, unrecorded} end)

    {result, %{requests: requests}} = EventPosts.update_status_card(@event_id, :draw)

    assert {result, requests} == {:ok, expected_requests}
  end

  # A duplicate whose delete Discord refused stays in the forum until a
  # sweep deletes it, which the organizer's Refresh tries again, and only
  # the log says so.
  test "logs a warning naming the event, each duplicate it could not delete and what sweeps again" do
    duplicate_id = "1578694137836750002"
    bot_user_id = "1578564390074974320"

    published = %Event{
      event_id: @event_id,
      title: "Picnic by the lake",
      description: "",
      status: "took_place",
      mode: :call_for_interest,
      schedule: nil,
      discord_server_id: "1100000000000000001",
      forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id}
    }

    posts =
      for id <- [@post_id, duplicate_id] do
        %ForumPost{
          id: id,
          owner_id: bot_user_id,
          name: published.title,
          applied_tag_ids: [],
          flags: 0,
          archived?: false,
          locked?: false
        }
      end

    expected_line =
      "[warning] The forum keeps duplicates of the post of event #{@event_id} that Discord " <>
        "refused to delete: #{duplicate_id} (:missing_permissions). The organizer's Refresh " <>
        "of the event's setup card tries them again; a " <>
        "refusal for a lasting reason, such as a missing permission, which /setup run again " <>
        "gives back, repeats until then. Until a sweep deletes them, or a moderator does, " <>
        "they stay."

    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, published} end)
    stub(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, hd(posts)} end)

    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id ->
      {:ok,
       %Forum{
         id: @forum_id,
         guild_id: "1100000000000000001",
         permission_overwrites: [],
         available_tags: [],
         flags: 16
       }}
    end)

    stub(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message -> :ok end)
    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, bot_user_id} end)
    stub(Bot.ForumPostsMock, :list_open_posts, fn _guild_id, @forum_id -> {:ok, posts} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)

    stub(Bot.ForumPostsMock, :fetch_first_message, fn _post_id ->
      {:ok, %{footer: StatusCard.post_marker(@event_id)}}
    end)

    stub(Bot.ForumPostsMock, :delete_post, fn ^duplicate_id -> {:error, :missing_permissions} end)

    {result, log} = with_log(fn -> EventPosts.draw(@event_id) end)

    assert {result, log =~ expected_line} == {:ok, true}
  end

  # A sweep that stopped leaves the post drawn, so the run is no failure,
  # but duplicates may stay until a sweep deletes them, which the
  # organizer's Refresh tries again.
  test "logs a warning naming the event, why its sweep stopped and what sweeps again" do
    published = %Event{
      event_id: @event_id,
      title: "Picnic by the lake",
      description: "",
      status: "took_place",
      mode: :call_for_interest,
      schedule: nil,
      discord_server_id: "1100000000000000001",
      forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id}
    }

    recorded = %ForumPost{
      id: @post_id,
      owner_id: "1578564390074974320",
      name: published.title,
      applied_tag_ids: [],
      flags: 0,
      archived?: false,
      locked?: false
    }

    expected_line =
      "[warning] The sweep for duplicates of the post of event #{@event_id} stopped: Discord " <>
        "refused at list_open_posts: :missing_access. The organizer's Refresh of the event's " <>
        "setup card sweeps again; a refusal for a lasting " <>
        "reason, such as a missing permission, which /setup run again gives back, repeats " <>
        "until then. Until a sweep deletes it, or a moderator does, a duplicate it left stays."

    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, published} end)
    stub(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, recorded} end)

    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id ->
      {:ok,
       %Forum{
         id: @forum_id,
         guild_id: "1100000000000000001",
         permission_overwrites: [],
         available_tags: [],
         flags: 16
       }}
    end)

    stub(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message -> :ok end)
    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, recorded.owner_id} end)

    stub(Bot.ForumPostsMock, :list_open_posts, fn _guild_id, @forum_id ->
      {:error, :missing_access}
    end)

    {result, log} = with_log(fn -> EventPosts.draw(@event_id) end)

    assert {result, log =~ expected_line} == {:ok, true}
  end

  test "gives why the run failed" do
    expect(Bot.ServerMock, :get_event, 2, fn @event_id, nil -> {:error, :unavailable} end)

    assert EventPosts.draw(@event_id) == {:error, {:read_event, :unavailable}}
  end

  # What the log line of a failed run says, to act on.
  for {failure, expected} <- [
        {{:tag_missing, "Scheduled"},
         "the forum has no Scheduled tag (someone renamed or deleted it): run /setup again, which puts the tags back"},
        {{:no_status_tag, "took_place"},
         "the event has no post yet and its status, took_place, has no tag to create one with"},
        {{:create_post, :missing_permissions},
         "Discord refused at create_post: :missing_permissions"},
        {:out_of_time,
         "too little time was left before the handler timeout to start, to go on looking for the post and create it, or to draw again an event that moved on meanwhile; the next run for the event, or a Refresh of its setup card, draws it"},
        {{:no_time_to_retry, {:read_event, :unavailable}},
         "the server failed at read_event: :unavailable, and too little time was left before the handler timeout to try again"},
        {{:read_discord_account, :rejected},
         "the server failed at read_discord_account: :rejected"},
        {{:read_participation, :rejected}, "the server failed at read_participation: :rejected"},
        {{:claim_request, :unavailable}, "the server failed at claim_request: :unavailable"},
        {{:complete_request, :rejected}, "the server failed at complete_request: :rejected"},
        {{:read_messages, :bot_user_unknown},
         "reading the channel's messages failed: :bot_user_unknown"},
        {{:open_channel, {:discord_unavailable, :timeout}},
         "the direct message failed at open_channel: {:discord_unavailable, :timeout}"},
        {{:send_notice, {:discord_unavailable, :timeout}},
         "the direct message failed at send_notice: {:discord_unavailable, :timeout}"},
        {:no_time_to_follow,
         "too little time was left before the handler timeout to start making the Person follow the post; the retry of the frozen event follows again"},
        {:no_post_recorded,
         "the event has no forum post yet, which the notice links to; the retry of the frozen event tells its organizers once its post is recorded"},
        {:post_not_recorded,
         "the server named no post for the event once its post was drawn and recorded; the retry of the frozen event follows again"}
      ] do
    test "says why a run failed: #{inspect(failure)}" do
      assert EventPosts.describe(unquote(Macro.escape(failure))) == unquote(expected)
    end
  end

  # What the error line of a failed follow says: a drawing inside it that
  # ran out of time is repaired by the retry of the frozen event, not by
  # a Refresh, which does not unfreeze it.
  for {failure, expected} <- [
        {:out_of_time,
         "too little time was left before the handler timeout to draw the post; the retry of the frozen event draws it and follows again"},
        {{:no_time_to_retry, {:read_event, :unavailable}},
         "the server failed at read_event: :unavailable, and too little time was left before the handler timeout to try again"},
        {{:mention, :missing_permissions}, "Discord refused at mention: :missing_permissions"}
      ] do
    test "says why a follow failed: #{inspect(failure)}" do
      assert EventPosts.describe_follow(unquote(Macro.escape(failure))) == unquote(expected)
    end
  end

  # What the error line of a failed withdrawal notice says when time ran
  # out: the search says it ran out of time and how many pages it read,
  # so a post too busy to search within a run shows as the cause, while
  # a search that read no page names what used the time instead; the
  # drawing of the post the notice handed over is repaired by the retry
  # of the frozen event.
  for {failure, expected} <- [
        {{:search_out_of_time, 0},
         "too little time was left before the handler timeout to read the first page of the post's messages, the drawing of the post or the reads before it having used the time; the retry of the frozen event searches again"},
        {{:search_out_of_time, 42},
         "the search for the notice in the post ran out of time after reading 42 pages of its messages since the withdrawal; the retry of the frozen event searches again, but a post with more messages since the withdrawal than a run can read in time keeps the event frozen until a Janus admin dismisses the held domain event"},
        {:out_of_time,
         "too little time was left before the handler timeout to draw the post; the retry of the frozen event draws it and tells the organizers"},
        {:no_time_to_close,
         "the notice is posted, but too little time was left before the handler timeout to close the post of the event, cancelled or done since; the retry of the frozen event finds the notice posted and closes the post"}
      ] do
    test "says why a withdrawal notice ran out of time: #{inspect(failure)}" do
      assert EventPosts.describe_notify(unquote(Macro.escape(failure))) == unquote(expected)
    end
  end

  # What the warning of a stopped sweep for duplicate notices says: the
  # notice is posted, so time running out only cut the sweep short.
  for {failure, expected} <- [
        {{:search_out_of_time, 3},
         "too little time was left before the handler timeout to read the next page of the post's messages, after reading 3"},
        {{:read_messages, :missing_access},
         "reading the channel's messages failed: :missing_access"}
      ] do
    test "says why a sweep for duplicate notices stopped: #{inspect(failure)}" do
      assert EventPosts.describe_stopped_notice_sweep(unquote(Macro.escape(failure))) ==
               unquote(expected)
    end
  end

  # What the warning of a duplicate notice the sweep left says of why:
  # Discord refused to delete it, or the run had too little time left to
  # try, which no refusal of Discord's caused.
  for {reason, expected} <- [
        {:missing_permissions, "that Discord refused to delete: :missing_permissions"},
        {:no_time_to_delete,
         "that the sweep had too little time left before the handler timeout to delete"}
      ] do
    test "says why a duplicate notice was left: #{inspect(reason)}" do
      assert EventPosts.describe_left_notice(unquote(reason)) == unquote(expected)
    end
  end

  # What the log line of a stopped sweep says: the post is drawn, so time
  # running out only cut the sweep short.
  for {failure, expected} <- [
        {:out_of_time, "too little time was left before the handler timeout to finish it"},
        {{:list_open_posts, :missing_access},
         "Discord refused at list_open_posts: :missing_access"}
      ] do
    test "says why a sweep stopped: #{inspect(failure)}" do
      assert EventPosts.describe_stopped_sweep(unquote(Macro.escape(failure))) ==
               unquote(expected)
    end
  end
end
