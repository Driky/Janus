defmodule Bot.Discord.Infrastructure.EventArchivedHandlerTest do
  use ExUnit.Case, async: true

  import Bot.Test.Mailbox
  import Bot.Test.ProcessLog
  import ExUnit.CaptureLog
  import Mox

  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventForumPost
  alias Bot.Discord.Domain.EventSchedule
  alias Bot.Discord.Domain.ForumPost
  alias Bot.Discord.Domain.StatusCard
  alias Bot.Discord.Infrastructure.DomainEventDispatcher
  alias Bot.Discord.Infrastructure.EventArchivedHandler
  alias Janus.Client.EventArchived
  alias Janus.Client.EventArchivedData

  setup :set_mox_private
  setup :verify_on_exit!

  # An event of its own: the tests running alongside log about theirs.
  @event_id "0193f1a2-7b3c-7def-8123-4567890a7c1d"
  @forum_id "1578694137836732426"
  @post_id "1578694137836750001"
  @bot_user_id "1578564390074974320"
  @done_tag_id "1578694137836731005"

  # The event took place with no expenses and is done: its post says so,
  # with the Done tag and no Interested button, then is closed and locked.
  test "redraws the post of the event archived as done, then closes and locks it" do
    done = event()

    expected_steps = [
      {:card_redrawn, %{embed: StatusCard.card(done)}},
      {:retagged, [@done_tag_id]},
      :closed_and_locked
    ]

    test_pid = self()

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, done} end)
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

    assert EventArchivedHandler.handle_event(event_archived()) == :ok
    assert received_in_order(3) == expected_steps
  end

  # The dispatcher logs only the shape of what a handler returns, so the
  # handler logs why, with what fixes it, as an error.
  test "logs why it could not draw the post, with what fixes it, and returns the failure" do
    untagged_forum = %{forum() | available_tags: []}

    expected_line =
      "[error] Drawing the forum post of done event #{@event_id} failed: the forum has no " <>
        "Done tag (someone renamed or deleted it): run /setup again, which puts the tags " <>
        "back. Meanwhile the organizer's Refresh on the setup card draws it."

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event()} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, untagged_forum} end)
    stub(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, open_post()} end)
    stub(Bot.ForumPostsMock, :close_and_lock_post, fn @post_id -> :ok end)

    {result, log} = with_log(fn -> EventArchivedHandler.handle_event(event_archived()) end)

    assert {result, log =~ expected_line} == {{:error, {:tag_missing, "Done"}}, true}
  end

  # Skipping a failed draw leaves the post open, saying the event is on,
  # with its Interested and Can't make it buttons, for good: the archiving
  # is the Event's last domain event, so no later one would redraw it.
  # That its failure freezes the Event is what the dispatcher test below
  # checks.
  test "says it is critical" do
    assert EventArchivedHandler.critical?()
  end

  # A lasting cause, such as a tag renamed, heals on the server's next
  # retry once /setup is run again, so the dispatcher hands the failure on
  # for the stream to freeze the Event, rather than move past it.
  test "has the dispatcher return a critical failure naming it when the draw fails" do
    untagged_forum = %{forum() | available_tags: []}
    position = "7421-52"
    task_supervisor = start_supervised!(Task.Supervisor)

    expected_error =
      "The domain event handler Bot.Discord.Infrastructure.EventArchivedHandler failed on " <>
        "EventArchived #{event_archived().id} (position #{position}): " <>
        "it returned {:error, {:tag_missing, a binary}}"

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event()} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, untagged_forum} end)
    stub(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, open_post()} end)
    stub(Bot.ForumPostsMock, :close_and_lock_post, fn @post_id -> :ok end)

    {result, _log} = with_log(fn -> dispatch(event_archived(), position, task_supervisor) end)

    assert result == {:critical_failure, expected_error}
  end

  # Nothing to draw: the server answers 404 for an event a reader acting
  # for no Person does not see, gone since, and the draw returns ok. No
  # retry could draw anything, so the Event never freezes.
  test "has the dispatcher return ok for an event the server no longer shows" do
    position = "7421-53"
    task_supervisor = start_supervised!(Task.Supervisor)

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:error, :not_found} end)

    result = dispatch(event_archived(), position, task_supervisor)

    assert result == :ok
  end

  # Nothing to draw: a moderator deleted the recorded post, which the
  # bot leaves be, and the draw logs it and returns ok. No retry could
  # draw it, so the Event never freezes.
  test "has the dispatcher return ok for an event whose recorded post is gone" do
    position = "7421-54"
    task_supervisor = start_supervised!(Task.Supervisor)

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event()} end)
    expect(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:error, :unknown_channel} end)

    {result, _log} = with_log(fn -> dispatch(event_archived(), position, task_supervisor) end)

    assert result == :ok
  end

  # The stream hands every domain event to every handler.
  test "leaves every other domain event alone" do
    took_place = %Janus.Client.EventTookPlace{
      id: "0193f1a2-7b3c-7def-8123-000000000001",
      type: "EventTookPlace",
      occurred_at: ~U[2026-12-06 09:59:00Z],
      data: %Janus.Client.EventTookPlaceData{event_id: @event_id}
    }

    assert EventArchivedHandler.handle_event(took_place) == :ok
  end

  defp dispatch(domain_event, position, task_supervisor) do
    DomainEventDispatcher.dispatch(domain_event, position,
      handlers: [EventArchivedHandler],
      task_supervisor: task_supervisor,
      timeout: 15_000
    )
  end

  defp event_archived do
    %EventArchived{
      id: "0193f1a2-7b3c-7def-8123-000000000004",
      type: "EventArchived",
      occurred_at: ~U[2026-12-06 10:00:00Z],
      data: %EventArchivedData{event_id: @event_id}
    }
  end

  defp event do
    %Event{
      event_id: @event_id,
      title: "Picnic by the lake",
      description: "",
      status: "done",
      mode: :fixed_date,
      schedule: %EventSchedule{
        starts_at: ~U[2026-12-05 18:00:00Z],
        ends_at: ~U[2026-12-05 21:00:00Z],
        time_zone: "Europe/Paris",
        duration_minutes: 180
      },
      discord_server_id: "1100000000000000001",
      forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id}
    }
  end

  # The post as the Scheduled status drew it, open: Took place has no tag
  # of its own, so the post kept it.
  defp open_post do
    %ForumPost{
      id: @post_id,
      owner_id: @bot_user_id,
      name: "Picnic by the lake",
      applied_tag_ids: ["1578694137836731003"],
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
          id: "1578694137836731003",
          name: "Scheduled",
          moderated: true,
          emoji_id: nil,
          emoji_name: nil
        },
        %Bot.Discord.Domain.ForumTag{
          id: @done_tag_id,
          name: "Done",
          moderated: true,
          emoji_id: nil,
          emoji_name: nil
        }
      ],
      flags: 16
    }
  end
end
