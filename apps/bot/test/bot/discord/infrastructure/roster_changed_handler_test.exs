defmodule Bot.Discord.Infrastructure.RosterChangedHandlerTest do
  # Not async: the status card edits run under a fixed name.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog
  import Mox

  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventForumPost
  alias Bot.Discord.Domain.ForumPost
  alias Bot.Discord.Infrastructure.RosterChangedHandler
  alias Bot.Discord.Infrastructure.StatusCardEdits
  alias Janus.Client.RosterChanged
  alias Janus.Client.RosterChangedData

  setup :set_mox_private
  setup :verify_on_exit!

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @guild_id "1100000000000000001"
  @forum_id "1578694137836732426"
  @post_id "1578694137836750001"
  @bot_user_id "1578564390074974320"
  @tag_id "1578694137836731001"

  # The stream handles one stream message after the other, so a handler
  # that waited for the redraw would keep the changes that follow from
  # collapsing into it.
  test "hands the change to the status card edits, returning before the card is redrawn" do
    test_pid = self()

    redraw = fn event_id, _sent_card ->
      send(test_pid, {:redrawing, event_id})

      receive do
        :never -> {:ok, nil}
      end
    end

    start_supervised!({StatusCardEdits, edits_options(redraw: redraw)})

    assert RosterChangedHandler.handle_event(roster_changed()) == :ok
    assert_receive {:redrawing, @event_id}
  end

  # The roster changed: the status card is redrawn from the event as the
  # server counts it now.
  test "redraws the status card of the event's post with the count the server gives" do
    expected_field = %{name: "Interested", value: "1"}
    test_pid = self()

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event()} end)
    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    stub(Bot.ForumPostsMock, :list_open_posts, fn @guild_id, @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, post()} end)

    expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, message ->
      send(test_pid, {:redrawn, message})
      :ok
    end)

    assert RosterChangedHandler.handle_event(roster_changed()) == :ok
    assert_received {:redrawn, %{embed: %{fields: fields}}}
    assert expected_field in fields
  end

  # The dispatcher logs only the shape of what a handler returns, so the
  # handler logs why, with what fixes it, as an error.
  test "logs why it could not redraw the post, saying the next change to the roster or the organizer's Refresh redraws it, and returns the failure" do
    untagged_forum = %{forum() | available_tags: []}

    expected_line =
      "[error] Redrawing the forum post of event #{@event_id} after a change to its roster " <>
        "failed: the forum has no Gauging interest tag (someone renamed or deleted it): run " <>
        "/setup again, which puts the tags back. The next change to the event's roster, or " <>
        "the organizer's Refresh on the setup card, redraws it."

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event()} end)
    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, untagged_forum} end)
    stub(Bot.ForumPostsMock, :list_open_posts, fn @guild_id, @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, post()} end)

    {result, log} = with_log(fn -> RosterChangedHandler.handle_event(roster_changed()) end)

    assert {result, log =~ expected_line} == {{:error, {:tag_missing, "Gauging interest"}}, true}
  end

  # The stream hands every domain event to every handler. InterestDeclared
  # is followed by a RosterChanged in the same transaction, so redrawing
  # on both would cost a click two edits of the post: the card is redrawn
  # on RosterChanged alone.
  for {label, domain_event} <- [
        {"InterestDeclared", :interest_declared},
        {"EventPublished", :event_published}
      ] do
    test "leaves #{label} alone, drawing nothing" do
      assert RosterChangedHandler.handle_event(domain_event(unquote(domain_event))) == :ok
    end
  end

  # The status card edits under their name, as the bot runs them, with
  # `changes`.
  defp edits_options(changes) do
    Keyword.merge(
      [
        name: StatusCardEdits,
        task_supervisor: start_supervised!(Task.Supervisor),
        window: 2_000,
        max_per_second: 10,
        timeout: 15_000
      ],
      changes
    )
  end

  defp domain_event(:interest_declared) do
    %Janus.Client.InterestDeclared{
      id: "0193f1a2-7b3c-7def-8123-000000000003",
      type: "InterestDeclared",
      occurred_at: ~U[2026-12-09 10:00:00Z],
      data: %Janus.Client.InterestDeclaredData{
        event_id: @event_id,
        person_id: "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"
      }
    }
  end

  defp domain_event(:event_published) do
    %Janus.Client.EventPublished{
      id: "0193f1a2-7b3c-7def-8123-000000000002",
      type: "EventPublished",
      occurred_at: ~U[2026-12-09 10:00:00Z],
      data: %Janus.Client.EventPublishedData{event_id: @event_id}
    }
  end

  defp roster_changed do
    %RosterChanged{
      id: "0193f1a2-7b3c-7def-8123-000000000004",
      type: "RosterChanged",
      occurred_at: ~U[2026-12-09 10:00:00Z],
      data: %RosterChangedData{event_id: @event_id}
    }
  end

  defp event do
    %Event{
      event_id: @event_id,
      title: "Picnic by the lake",
      description: "",
      status: "gauging_interest",
      schedule: nil,
      discord_server_id: @guild_id,
      forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id},
      interested_count: 1
    }
  end

  defp post do
    %ForumPost{
      id: @post_id,
      owner_id: @bot_user_id,
      name: "Picnic by the lake",
      applied_tag_ids: [@tag_id],
      flags: 0,
      archived?: false,
      locked?: false
    }
  end

  defp forum do
    %Bot.Discord.Domain.Forum{
      id: @forum_id,
      guild_id: @guild_id,
      permission_overwrites: [],
      available_tags: [
        %Bot.Discord.Domain.ForumTag{
          id: @tag_id,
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
