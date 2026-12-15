defmodule Bot.Discord.Infrastructure.AttendanceConfirmedHandlerTest do
  use ExUnit.Case, async: true

  import Bot.Test.Mailbox
  import Mox

  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventForumPost
  alias Bot.Discord.Domain.EventSchedule
  alias Bot.Discord.Domain.PersonalEventView
  alias Bot.Discord.Infrastructure.AttendanceConfirmedHandler
  alias Janus.Client.AttendanceConfirmed
  alias Janus.Client.AttendanceConfirmedData
  alias Janus.Client.RosterChanged
  alias Janus.Client.RosterChangedData

  setup :set_mox_private
  setup :verify_on_exit!

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e10"
  @discord_user_id "80351110224678913"
  @forum_id "1578694137836732426"
  @post_id "1578694137836750001"

  # The Person is on the event's roster, Going.
  setup do
    stub(Bot.ServerMock, :get_personal_event_view, fn @event_id, @person_id ->
      {:ok,
       %PersonalEventView{
         person_id: @person_id,
         event: event(),
         participation_status: "going",
         roster: []
       }}
    end)

    # Not a member of the post's thread yet, so the follow edits it.
    stub(Bot.ForumPostsMock, :member_of_post, fn _post_id, _user_id -> {:ok, :not_member} end)

    :ok
  end

  # The Person clicked Going, from the status card or a confirm request:
  # they follow the event's post, as Interested makes them, so the
  # mentions and messages posted in it reach them.
  test "makes the Person who confirmed Going follow the event's post" do
    mention = %{content: "<@#{@discord_user_id}>", mentions: [@discord_user_id]}
    cleared = %{content: "", mentions: []}
    test_pid = self()

    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event()} end)

    expect(Bot.ServerMock, :get_person_discord_account, fn @person_id ->
      {:ok, @discord_user_id}
    end)

    expect(Bot.ForumPostsMock, :edit_first_message_text, 2, fn @post_id, text ->
      send(test_pid, {:text_edited, text})
      :ok
    end)

    assert AttendanceConfirmedHandler.handle_event(attendance_confirmed()) == :ok
    assert received_in_order(2) == [{:text_edited, mention}, {:text_edited, cleared}]
  end

  # A Person who confirmed Going and withdrew before the handler ran (a
  # late replay, or the retry of a frozen Event) is off the roster, and
  # comes back only on their own: their post is not followed. Any edit of
  # the post fails the test, since the mock has no expectation.
  test "follows nothing for a Person who withdrew since they confirmed Going" do
    withdrawn = %PersonalEventView{
      person_id: @person_id,
      event: event(),
      participation_status: "withdrawn",
      roster: []
    }

    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event()} end)

    stub(Bot.ServerMock, :get_person_discord_account, fn @person_id ->
      {:ok, @discord_user_id}
    end)

    expect(Bot.ServerMock, :get_personal_event_view, fn @event_id, @person_id ->
      {:ok, withdrawn}
    end)

    assert AttendanceConfirmedHandler.handle_event(attendance_confirmed()) == :ok
  end

  # The stream hands every domain event to every handler; the
  # RosterChanged recorded after AttendanceConfirmed has the card redrawn
  # by its own handler. Any server or Discord call fails the test, since
  # the mocks have no expectation.
  test "leaves every other domain event alone, following nothing" do
    roster_changed = %RosterChanged{
      id: "0193f1a2-7b3c-7def-8123-000000000002",
      event_id: @event_id,
      type: "RosterChanged",
      occurred_at: ~U[2026-12-01 18:30:00Z],
      data: %RosterChangedData{event_id: @event_id}
    }

    assert AttendanceConfirmedHandler.handle_event(roster_changed) == :ok
  end

  # Following is a one-time effect no redraw of the post repeats, and the
  # messages posted in it later rely on it: skipping a failed follow loses
  # it for good, so a failure freezes the Event.
  test "is critical" do
    assert AttendanceConfirmedHandler.critical?()
  end

  defp attendance_confirmed do
    %AttendanceConfirmed{
      id: "0193f1a2-7b3c-7def-8123-000000000001",
      event_id: @event_id,
      type: "AttendanceConfirmed",
      occurred_at: ~U[2026-12-01 18:30:00Z],
      data: %AttendanceConfirmedData{event_id: @event_id, person_id: @person_id}
    }
  end

  # A scheduled event whose post is recorded.
  defp event do
    %Event{
      event_id: @event_id,
      title: "Picnic by the lake",
      description: "Bring something to share.",
      status: "scheduled",
      mode: :fixed_date,
      schedule: %EventSchedule{
        starts_at: ~U[2027-06-12 16:00:00Z],
        ends_at: ~U[2027-06-12 19:00:00Z],
        time_zone: "Europe/Paris",
        duration_minutes: 180
      },
      discord_server_id: "1100000000000000001",
      forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id},
      organizers: []
    }
  end
end
