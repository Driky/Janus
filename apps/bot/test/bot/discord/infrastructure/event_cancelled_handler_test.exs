defmodule Bot.Discord.Infrastructure.EventCancelledHandlerTest do
  use ExUnit.Case, async: true

  import Bot.Test.Mailbox
  import ExUnit.CaptureLog
  import Mox

  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventForumPost
  alias Bot.Discord.Domain.ForumPost
  alias Bot.Discord.Domain.StatusCard
  alias Bot.Discord.Infrastructure.DomainEventDispatcher
  alias Bot.Discord.Infrastructure.EventCancelledHandler
  alias Janus.Client.EventCancelled
  alias Janus.Client.EventCancelledData

  setup :set_mox_private
  setup :verify_on_exit!

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"
  @forum_id "1578694137836732426"
  @post_id "1578694137836750001"
  @bot_user_id "1578564390074974320"
  @cancelled_tag_id "1578694137836731006"

  # The event is cancelled: its post says so, with the Cancelled tag and
  # no Interested button, then is closed and locked.
  test "redraws the post of the event cancelled, then closes and locks it" do
    cancelled = event()

    expected_steps = [
      {:card_redrawn, %{embed: StatusCard.card(cancelled)}},
      {:retagged, [@cancelled_tag_id]},
      :closed_and_locked
    ]

    test_pid = self()

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, cancelled} end)
    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    stub(Bot.ForumPostsMock, :list_open_posts, fn _guild_id, @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, open_post()} end)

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

    assert EventCancelledHandler.handle_event(event_cancelled()) == :ok
    assert received_in_order(3) == expected_steps
  end

  # A draft cancelled before it was published has no post, and a reader
  # acting for no Person does not see it: the server answers 404, so there
  # is nothing to draw, and nothing failed. No Discord port is expected,
  # so any call to one fails the test. The log captured holds what the
  # tests running alongside log too, so it is checked for this event only.
  test "draws nothing for a draft cancelled before it was published, and fails nothing" do
    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:error, :not_found} end)

    {result, log} = with_log(fn -> EventCancelledHandler.handle_event(event_cancelled()) end)

    assert result == :ok
    refute log =~ @event_id
  end

  # The dispatcher logs only the shape of what a handler returns, so the
  # handler logs why, with what fixes it, as an error.
  test "logs why it could not draw the post, with what fixes it, and returns the failure" do
    untagged_forum = %{forum() | available_tags: []}

    expected_line =
      "[error] Drawing the forum post of cancelled event #{@event_id} failed: the forum has " <>
        "no Cancelled tag (someone renamed or deleted it): run /setup again, which puts the " <>
        "tags back. Meanwhile the organizer's Refresh on the setup card draws it."

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event()} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, untagged_forum} end)
    stub(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, open_post()} end)
    stub(Bot.ForumPostsMock, :close_and_lock_post, fn @post_id -> :ok end)

    {result, log} = with_log(fn -> EventCancelledHandler.handle_event(event_cancelled()) end)

    assert {result, log =~ expected_line} == {{:error, {:tag_missing, "Cancelled"}}, true}
  end

  # Skipping a failed draw leaves the post open, saying the Event is on,
  # for good: a cancelled Event gets almost no later domain event that
  # would redraw it.
  # That its failure freezes the Event is what the dispatcher test below
  # checks.
  test "says it is critical" do
    assert EventCancelledHandler.critical?()
  end

  # A lasting cause, such as a tag renamed, heals on the server's next
  # retry once /setup is run again, so the dispatcher hands the failure on
  # for the stream to freeze the Event, rather than move past it.
  test "has the dispatcher return a critical failure naming it when the draw fails" do
    untagged_forum = %{forum() | available_tags: []}
    position = "7421-32"
    task_supervisor = start_supervised!(Task.Supervisor)

    expected_error =
      "The domain event handler Bot.Discord.Infrastructure.EventCancelledHandler failed on " <>
        "EventCancelled #{event_cancelled().id} (position #{position}): " <>
        "it returned {:error, {:tag_missing, a binary}}"

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event()} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, untagged_forum} end)
    stub(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, open_post()} end)
    stub(Bot.ForumPostsMock, :close_and_lock_post, fn @post_id -> :ok end)

    {result, _log} =
      with_log(fn ->
        DomainEventDispatcher.dispatch(event_cancelled(), position,
          handlers: [EventCancelledHandler],
          task_supervisor: task_supervisor,
          timeout: 15_000
        )
      end)

    assert result == {:critical_failure, expected_error}
  end

  # The draw takes the status the server reads now. A cancelled event
  # keeps its Cancelled tag, so this arises only when the server reads a
  # status the bot has no tag for (one a newer server added): no retry
  # can create the post then, and freezing the Event would hold it back
  # for good.
  test "has the dispatcher return ok for an event with no post whose status has no tag to create one with" do
    untagged_status = %{event() | status: "took_place", forum_post: no_post()}
    position = "7421-34"
    task_supervisor = start_supervised!(Task.Supervisor)

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, untagged_status} end)
    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    stub(Bot.ForumPostsMock, :list_open_posts, fn _guild_id, @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)

    {result, _log} =
      with_log(fn ->
        DomainEventDispatcher.dispatch(event_cancelled(), position,
          handlers: [EventCancelledHandler],
          task_supervisor: task_supervisor,
          timeout: 15_000
        )
      end)

    assert result == :ok
  end

  # Nothing fails, so nothing else logs it: the handler says the event
  # will not get a post, and why.
  test "warns that an event with no post whose status has no tag will not get a post" do
    untagged_status = %{event() | status: "took_place", forum_post: no_post()}

    expected_line =
      "[warning] The cancelled event #{@event_id} has no forum post, and its status, " <>
        "took_place, has no tag to create one with, so it will not get a post."

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, untagged_status} end)
    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    stub(Bot.ForumPostsMock, :list_open_posts, fn _guild_id, @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)

    {_result, log} = with_log(fn -> EventCancelledHandler.handle_event(event_cancelled()) end)

    assert log =~ expected_line
  end

  # Nothing to draw: a reader acting for no Person does not see an event
  # that is not published, so the server answers 404, and the draw
  # returns ok. No retry could draw anything, so the Event never freezes.
  test "has the dispatcher return ok for an event that is not published" do
    position = "7421-37"
    task_supervisor = start_supervised!(Task.Supervisor)

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:error, :not_found} end)

    result = dispatch(event_cancelled(), position, task_supervisor)

    assert result == :ok
  end

  # Nothing to draw: a moderator deleted the recorded post, which the
  # bot leaves be (the server keeps the first post recorded), and the
  # draw logs it and returns ok. No retry could draw it, so the Event
  # never freezes.
  test "has the dispatcher return ok for an event whose recorded post is gone" do
    with_post = %{
      event()
      | forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id}
    }

    position = "7421-38"
    task_supervisor = start_supervised!(Task.Supervisor)

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, with_post} end)
    expect(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:error, :unknown_channel} end)

    {result, _log} = with_log(fn -> dispatch(event_cancelled(), position, task_supervisor) end)

    assert result == :ok
  end

  # The stream hands every domain event to every handler.
  test "leaves every other domain event alone" do
    published = %Janus.Client.EventPublished{
      id: "0193f1a2-7b3c-7def-8123-000000000001",
      type: "EventPublished",
      occurred_at: ~U[2026-12-06 10:00:00Z],
      data: %Janus.Client.EventPublishedData{event_id: @event_id}
    }

    assert EventCancelledHandler.handle_event(published) == :ok
  end

  defp dispatch(domain_event, position, task_supervisor) do
    DomainEventDispatcher.dispatch(domain_event, position,
      handlers: [EventCancelledHandler],
      task_supervisor: task_supervisor,
      timeout: 15_000
    )
  end

  defp event_cancelled do
    %EventCancelled{
      id: "0193f1a2-7b3c-7def-8123-000000000003",
      type: "EventCancelled",
      occurred_at: ~U[2026-12-06 10:00:00Z],
      data: %EventCancelledData{event_id: @event_id, person_id: @person_id}
    }
  end

  defp event do
    %Event{
      event_id: @event_id,
      title: "Picnic by the lake",
      description: "",
      status: "cancelled",
      mode: :call_for_interest,
      schedule: nil,
      discord_server_id: "1100000000000000001",
      forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id}
    }
  end

  # A published event whose post was never recorded.
  defp no_post, do: %EventForumPost{forum_channel_id: @forum_id, post_id: nil}

  # The post as the Gauging interest status drew it, open.
  defp open_post do
    %ForumPost{
      id: @post_id,
      owner_id: @bot_user_id,
      name: "Picnic by the lake",
      applied_tag_ids: ["1578694137836731001"],
      flags: 0,
      archived?: false,
      locked?: false
    }
  end

  defp forum do
    %Bot.Discord.Domain.Forum{
      id: @forum_id,
      guild_id: "1100000000000000001",
      permission_overwrites: [],
      available_tags: [
        %Bot.Discord.Domain.ForumTag{
          id: "1578694137836731001",
          name: "Gauging interest",
          moderated: true,
          emoji_id: nil,
          emoji_name: nil
        },
        %Bot.Discord.Domain.ForumTag{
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
