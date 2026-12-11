defmodule Bot.Discord.Infrastructure.EventPublishedHandlerTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog
  import Mox

  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventForumPost
  alias Bot.Discord.Infrastructure.DomainEventDispatcher
  alias Bot.Discord.Infrastructure.EventPublishedHandler
  alias Janus.Client.EventPublished
  alias Janus.Client.EventPublishedData

  setup :set_mox_private
  setup :verify_on_exit!

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @forum_id "1578694137836732426"
  @post_id "1578694137836750001"
  @bot_user_id "1578564390074974320"

  # The event is published: the bot creates its post in the forum fixed at
  # publish, with its status card, and records it.
  test "draws the forum post of the event published" do
    published = event()
    test_pid = self()

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, published} end)
    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    stub(Bot.ForumPostsMock, :list_open_posts, fn _guild_id, @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)

    expect(Bot.ForumPostsMock, :create_post, fn @forum_id, _title, _tag_ids, message ->
      send(test_pid, {:created, message})
      {:ok, @post_id}
    end)

    expect(Bot.ServerMock, :record_forum_post, fn @event_id, @post_id -> {:ok, published} end)

    assert EventPublishedHandler.handle_event(event_published()) == :ok
    assert_received {:created, %{embed: %{footer: "Event ID " <> @event_id}}}
  end

  # The dispatcher logs only the shape of what a handler returns, so the
  # handler logs why, with what fixes it, as an error. The stream logs
  # that the Event froze; meanwhile Refresh draws the post.
  test "logs why it could not draw the post, with what fixes it, and returns the failure" do
    untagged_forum = %{forum() | available_tags: []}

    expected_line =
      "[error] Drawing the forum post of event #{@event_id} failed: the forum has no " <>
        "Gauging interest tag (someone renamed or deleted it): run /setup again, which puts " <>
        "the tags back. Meanwhile the organizer's Refresh on the setup card draws it."

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event()} end)
    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, untagged_forum} end)
    stub(Bot.ForumPostsMock, :list_open_posts, fn _guild_id, @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)

    {result, log} = with_log(fn -> EventPublishedHandler.handle_event(event_published()) end)

    assert {result, log =~ expected_line} == {{:error, {:tag_missing, "Gauging interest"}}, true}
  end

  # Skipping a failed draw loses the post for good in practice: no later
  # domain event of the Event comes without it, since a RosterChanged
  # needs a click on its Interested button.
  # That its failure freezes the Event is what the dispatcher test below
  # checks.
  test "says it is critical" do
    assert EventPublishedHandler.critical?()
  end

  # A lasting cause, such as a tag renamed, heals on the server's next
  # retry once /setup is run again, so the dispatcher hands the failure on
  # for the stream to freeze the Event, rather than move past it.
  test "has the dispatcher return a critical failure naming it when the draw fails" do
    untagged_forum = %{forum() | available_tags: []}
    position = "7421-31"
    task_supervisor = start_supervised!(Task.Supervisor)

    expected_error =
      "The domain event handler Bot.Discord.Infrastructure.EventPublishedHandler failed on " <>
        "EventPublished #{event_published().id} (position #{position}): " <>
        "it returned {:error, {:tag_missing, a binary}}"

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event()} end)
    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, untagged_forum} end)
    stub(Bot.ForumPostsMock, :list_open_posts, fn _guild_id, @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)

    {result, _log} =
      with_log(fn ->
        DomainEventDispatcher.dispatch(event_published(), position,
          handlers: [EventPublishedHandler],
          task_supervisor: task_supervisor,
          timeout: 15_000
        )
      end)

    assert result == {:critical_failure, expected_error}
  end

  # The event took place before any draw created its post (the first draw
  # failed, and the scheduler marked it took place while the Event was
  # frozen): Took place has no tag, and a locked forum requires one on
  # every post, so no retry can ever create it, and freezing the Event
  # would hold it back for good.
  test "has the dispatcher return ok for an event with no post whose status has no tag to create one with" do
    took_place = %{event() | status: "took_place"}
    position = "7421-33"
    task_supervisor = start_supervised!(Task.Supervisor)

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, took_place} end)
    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    stub(Bot.ForumPostsMock, :list_open_posts, fn _guild_id, @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)

    {result, _log} =
      with_log(fn ->
        DomainEventDispatcher.dispatch(event_published(), position,
          handlers: [EventPublishedHandler],
          task_supervisor: task_supervisor,
          timeout: 15_000
        )
      end)

    assert result == :ok
  end

  # Nothing fails, so nothing else logs it: the handler says the event
  # gets no post until it is done, and why.
  test "warns that an event with no post whose status has no tag gets none until it is done" do
    took_place = %{event() | status: "took_place"}

    expected_line =
      "[warning] The event #{@event_id} has no forum post, and its status, took_place, has " <>
        "no tag to create one with, so it gets no post until it is done, when its archiving " <>
        "draws the post closed and locked."

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, took_place} end)
    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    stub(Bot.ForumPostsMock, :list_open_posts, fn _guild_id, @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)

    {_result, log} = with_log(fn -> EventPublishedHandler.handle_event(event_published()) end)

    assert log =~ expected_line
  end

  # Nothing to draw: a reader acting for no Person does not see an event
  # that is not published, so the server answers 404, and the draw
  # returns ok. No retry could draw anything, so the Event never freezes.
  test "has the dispatcher return ok for an event that is not published" do
    position = "7421-35"
    task_supervisor = start_supervised!(Task.Supervisor)

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:error, :not_found} end)

    result = dispatch(event_published(), position, task_supervisor)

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

    position = "7421-36"
    task_supervisor = start_supervised!(Task.Supervisor)

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, with_post} end)
    expect(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:error, :unknown_channel} end)

    {result, _log} = with_log(fn -> dispatch(event_published(), position, task_supervisor) end)

    assert result == :ok
  end

  # The stream hands every domain event to every handler.
  test "leaves every other domain event alone" do
    drafted = %Janus.Client.EventDrafted{
      id: "0193f1a2-7b3c-7def-8123-000000000002",
      type: "EventDrafted",
      occurred_at: ~U[2026-12-06 10:00:00Z],
      data: %Janus.Client.EventDraftedData{event_id: @event_id, mode: "fixed_date"}
    }

    assert EventPublishedHandler.handle_event(drafted) == :ok
  end

  defp dispatch(domain_event, position, task_supervisor) do
    DomainEventDispatcher.dispatch(domain_event, position,
      handlers: [EventPublishedHandler],
      task_supervisor: task_supervisor,
      timeout: 15_000
    )
  end

  defp event_published do
    %EventPublished{
      id: "0193f1a2-7b3c-7def-8123-000000000001",
      type: "EventPublished",
      occurred_at: ~U[2026-12-06 10:00:00Z],
      data: %EventPublishedData{event_id: @event_id}
    }
  end

  defp event do
    %Event{
      event_id: @event_id,
      title: "Picnic by the lake",
      description: "",
      status: "gauging_interest",
      mode: :call_for_interest,
      schedule: nil,
      discord_server_id: "1100000000000000001",
      forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: nil}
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
        }
      ],
      flags: 16
    }
  end
end
