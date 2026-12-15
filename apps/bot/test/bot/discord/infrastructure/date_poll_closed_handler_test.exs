defmodule Bot.Discord.Infrastructure.DatePollClosedHandlerTest do
  use ExUnit.Case, async: true

  import Bot.Test.Mailbox
  import ExUnit.CaptureLog
  import Mox

  alias Bot.Discord.Domain.DatePoll
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventForumPost
  alias Bot.Discord.Domain.ForumPost
  alias Bot.Discord.Domain.StatusCard
  alias Bot.Discord.Infrastructure.DatePollClosedHandler
  alias Bot.Discord.Infrastructure.DomainEventDispatcher
  alias Janus.Client.DatePollClosed
  alias Janus.Client.DatePollClosedData

  setup :set_mox_private
  setup :verify_on_exit!

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @forum_id "1578694137836732426"
  @post_id "1578694137836750001"
  @bot_user_id "1578564390074974320"
  @picking_a_date_tag_id "1578694137836731002"
  @date_poll_id "0193f1a2-7b3c-7def-8123-456789abcd01"

  # The event stays picking a date, so its post keeps its tag; its status
  # card says the organizers pick the date where it said until when to
  # vote, and offers no vote.
  test "redraws the post of the event whose date poll closed: its status card says it is closed and that the organizers pick the date, with nothing to vote from" do
    picking_a_date = event()
    card = StatusCard.card(picking_a_date)

    expected_steps = [
      {:card_redrawn, %{embed: card}},
      {:retagged, [@picking_a_date_tag_id]}
    ]

    expected_poll_field = %{name: "Date poll", value: "Closed: the organizers pick the date."}
    expected_controls = ["Interested", "Can't make it", "Details"]
    test_pid = self()

    expect(Bot.ServerMock, :get_event, 2, fn @event_id, nil -> {:ok, picking_a_date} end)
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

    assert DatePollClosedHandler.handle_event(date_poll_closed()) == :ok

    assert {received_in_order(2), Enum.at(card.fields, 1), Enum.map(card.controls, & &1.label)} ==
             {expected_steps, expected_poll_field, expected_controls}
  end

  # The dispatcher logs only the shape of what a handler returns, so the
  # handler logs why, with what fixes it, as an error.
  test "logs why it could not draw the post, with what fixes it, and returns the failure" do
    untagged_forum = %{forum() | available_tags: []}

    expected_line =
      "[error] Drawing the forum post of event #{@event_id}, whose date poll closed, " <>
        "failed: the forum has no Picking a date tag (someone renamed or deleted it): run " <>
        "/setup again, which puts the tags back. Meanwhile the organizer's Refresh on the " <>
        "setup card draws it."

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event()} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, untagged_forum} end)
    stub(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, open_post()} end)

    {result, log} = with_log(fn -> DatePollClosedHandler.handle_event(date_poll_closed()) end)

    assert {result, log =~ expected_line} == {{:error, {:tag_missing, "Picking a date"}}, true}
  end

  # Skipping a failed draw leaves the card asking for votes the server
  # refuses: an event whose organizers never act gets no later domain
  # event that would redraw it. That its failure freezes the Event is what
  # the dispatcher test below checks.
  test "says it is critical" do
    assert DatePollClosedHandler.critical?()
  end

  # A lasting cause, such as a tag renamed, heals on the server's next
  # retry once /setup is run again, so the dispatcher hands the failure on
  # for the stream to freeze the Event, rather than move past it.
  test "has the dispatcher return a critical failure naming it when the draw fails" do
    untagged_forum = %{forum() | available_tags: []}
    position = "7421-32"
    task_supervisor = start_supervised!(Task.Supervisor)

    expected_error =
      "The domain event handler Bot.Discord.Infrastructure.DatePollClosedHandler failed on " <>
        "DatePollClosed #{date_poll_closed().id} (position #{position}): " <>
        "it returned {:error, {:tag_missing, a binary}}"

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event()} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, untagged_forum} end)
    stub(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, open_post()} end)

    {result, _log} =
      with_log(fn ->
        DomainEventDispatcher.dispatch(date_poll_closed(), position,
          handlers: [DatePollClosedHandler],
          task_supervisor: task_supervisor,
          timeout: 15_000
        )
      end)

    assert result == {:critical_failure, expected_error}
  end

  # The stream hands every domain event to every handler.
  test "leaves every other domain event alone" do
    published = %Janus.Client.EventPublished{
      id: "0193f1a2-7b3c-7def-8123-000000000001",
      type: "EventPublished",
      occurred_at: ~U[2026-12-06 10:00:00Z],
      data: %Janus.Client.EventPublishedData{event_id: @event_id}
    }

    assert DatePollClosedHandler.handle_event(published) == :ok
  end

  defp date_poll_closed do
    %DatePollClosed{
      id: "0193f1a2-7b3c-7def-8123-000000000003",
      type: "DatePollClosed",
      event_id: @event_id,
      event_version: 4,
      occurred_at: ~U[2026-12-06 10:00:30Z],
      data: %DatePollClosedData{
        event_id: @event_id,
        date_poll_id: @date_poll_id,
        reason: "deadline"
      }
    }
  end

  defp event do
    %Event{
      event_id: @event_id,
      title: "Picnic by the lake",
      description: "",
      status: "picking_a_date",
      mode: :call_for_interest,
      schedule: nil,
      date_poll: %DatePoll{
        date_poll_id: @date_poll_id,
        status: "closed",
        deadline_at: ~U[2026-12-06 10:00:00Z],
        duration_minutes: 180,
        time_zone: "Europe/Paris",
        bump_every_day: false,
        options: [
          %{
            option_id: "0193f1a2-7b3c-7def-8123-456789abcd11",
            starts_at: ~U[2099-06-13 16:00:00Z]
          },
          %{
            option_id: "0193f1a2-7b3c-7def-8123-456789abcd12",
            starts_at: ~U[2099-06-14 16:00:00Z]
          }
        ]
      },
      discord_server_id: "1100000000000000001",
      forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id}
    }
  end

  # The post as the opening of the poll drew it, open.
  defp open_post do
    %ForumPost{
      id: @post_id,
      owner_id: @bot_user_id,
      name: "Picnic by the lake",
      applied_tag_ids: [@picking_a_date_tag_id],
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
          id: @picking_a_date_tag_id,
          name: "Picking a date",
          moderated: true,
          emoji_id: nil,
          emoji_name: nil
        }
      ],
      flags: 16
    }
  end
end
