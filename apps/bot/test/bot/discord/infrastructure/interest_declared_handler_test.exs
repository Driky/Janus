defmodule Bot.Discord.Infrastructure.InterestDeclaredHandlerTest do
  use ExUnit.Case, async: true

  import Bot.Test.Mailbox
  import Bot.Test.ProcessLog
  import ExUnit.CaptureLog
  import Mox

  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventForumPost
  alias Bot.Discord.Domain.ForumPost
  alias Bot.Discord.Domain.PersonalEventView
  alias Bot.Discord.Infrastructure.InterestDeclaredHandler
  alias Janus.Client.InterestDeclared
  alias Janus.Client.InterestDeclaredData
  alias Janus.Client.RosterChanged
  alias Janus.Client.RosterChangedData

  setup :set_mox_private
  setup :verify_on_exit!

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e10"
  @discord_user_id "80351110224678913"
  @forum_id "1578694137836732426"
  @post_id "1578694137836750001"

  # The Person is on the event's roster, Interested.
  setup do
    stub(Bot.ServerMock, :get_personal_event_view, fn @event_id, @person_id ->
      {:ok,
       %PersonalEventView{
         person_id: @person_id,
         event: event(),
         participation_status: "interested",
         roster: []
       }}
    end)

    # Not a member of the post's thread yet, so the follow edits it.
    stub(Bot.ForumPostsMock, :member_of_post, fn _post_id, _user_id -> {:ok, :not_member} end)

    :ok
  end

  # The Person clicked Interested: they follow the event's post, so the
  # mentions and messages posted in it reach them.
  test "makes the Person who declared interest follow the event's post" do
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

    assert InterestDeclaredHandler.handle_event(interest_declared()) == :ok
    assert received_in_order(2) == [{:text_edited, mention}, {:text_edited, cleared}]
  end

  # The stream hands every domain event to every handler; the
  # RosterChanged recorded after InterestDeclared has the card redrawn by
  # its own handler. Any server or Discord call fails the test, since the
  # mocks have no expectation.
  test "leaves every other domain event alone, following nothing" do
    roster_changed = %RosterChanged{
      id: "0193f1a2-7b3c-7def-8123-000000000002",
      event_id: @event_id,
      type: "RosterChanged",
      occurred_at: ~U[2026-12-01 18:30:00Z],
      data: %RosterChangedData{event_id: @event_id}
    }

    assert InterestDeclaredHandler.handle_event(roster_changed) == :ok
  end

  # Following is a one-time effect no redraw of the post repeats, and the
  # milestones, digests and poll bumps posted later rely on it: skipping
  # a failed follow loses it for good, so a failure freezes the Event.
  test "is critical" do
    assert InterestDeclaredHandler.critical?()
  end

  # The failure goes back to the dispatcher, which freezes the Event since
  # the handler is critical: its retry follows once Discord takes the
  # edit. The log says which follow failed and why.
  test "returns and logs why the follow failed" do
    refusal = :missing_permissions
    expected_failure = {:error, {:mention, refusal}}

    expected_line =
      "[error] Making Person #{@person_id} follow the forum post of event #{@event_id} failed: "

    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event()} end)

    stub(Bot.ServerMock, :get_person_discord_account, fn @person_id ->
      {:ok, @discord_user_id}
    end)

    expect(Bot.ForumPostsMock, :edit_first_message_text, fn @post_id, _text ->
      {:error, refusal}
    end)

    {result, log} = with_log(fn -> InterestDeclaredHandler.handle_event(interest_declared()) end)

    assert {result, log =~ expected_line} == {expected_failure, true}
  end

  # The Person follows already, so the Event is not frozen over a mention
  # Discord would not edit away; the redraw of the card on the
  # RosterChanged that follows clears it. The warning names the event and
  # the post, never the member.
  test "succeeds, warning of the mention left on the status card, when Discord refuses to edit it away" do
    refusal = {:discord_unavailable, :timeout}

    expected_line =
      "[warning] The mention that made a Person follow the forum post #{@post_id} of event " <>
        "#{@event_id} is left on its status card: "

    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event()} end)

    stub(Bot.ServerMock, :get_person_discord_account, fn @person_id ->
      {:ok, @discord_user_id}
    end)

    expect(Bot.ForumPostsMock, :edit_first_message_text, fn @post_id, _mention -> :ok end)

    expect(Bot.ForumPostsMock, :edit_first_message_text, fn @post_id, _cleared ->
      {:error, refusal}
    end)

    # The handler logs in the process that runs it, and the tests running
    # alongside log too, some of them this Discord user ID: the test
    # process's log alone tells that no line of this run names it.
    {result, log} =
      with_log_of([self()], fn -> InterestDeclaredHandler.handle_event(interest_declared()) end)

    assert {result, log =~ expected_line, log =~ @discord_user_id} == {:ok, true, false}
  end

  # A post or status card a moderator deleted can never be followed, now or
  # on a retry, so the event is not frozen over it: the warning names the
  # event and the post, as drawing the post does.
  test "succeeds, warning that the post is gone, when a moderator deleted the status card" do
    expected_line =
      "[warning] Person #{@person_id}, who declared interest in event #{@event_id}, cannot " <>
        "follow its forum post #{@post_id}: the post is gone from Discord"

    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event()} end)

    stub(Bot.ServerMock, :get_person_discord_account, fn @person_id ->
      {:ok, @discord_user_id}
    end)

    expect(Bot.ForumPostsMock, :edit_first_message_text, fn @post_id, _mention ->
      {:error, :unknown_message}
    end)

    {result, log} = with_log(fn -> InterestDeclaredHandler.handle_event(interest_declared()) end)

    assert {result, log =~ expected_line} == {:ok, true}
  end

  # Closing a cancelled event's post is the EventCancelled handler's job,
  # which logs and moves on: a follow that could not check or close it,
  # and did not reopen it, warns of it and does not freeze the event.
  test "succeeds, warning that the post of a cancelled event may be left open, when Discord refuses to read it" do
    expected_line =
      "[warning] Event #{@event_id} is cancelled or done, and its forum post #{@post_id} may " <>
        "be left open: Discord refused at read_post: :missing_access."

    stub(Bot.ServerMock, :get_event, fn @event_id, nil ->
      {:ok, %{event() | status: "cancelled"}}
    end)

    expect(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:error, :missing_access} end)

    {result, log} = with_log(fn -> InterestDeclaredHandler.handle_event(interest_declared()) end)

    assert {result, log =~ expected_line} == {:ok, true}
  end

  # Nothing to follow is no failure, so the Event is not frozen; the log
  # says why nothing was done, naming the Person by PersonId alone.
  for {label, event_read, account, participation_status, expected_why} <- [
        {"a Person with no Discord account", :published, {:ok, nil}, "interested",
         "the Person has no Discord account"},
        {"a PersonId no Person has", :published, {:error, :not_found}, "interested",
         "no Person has the PersonId any more"},
        {"an event a reader acting for no Person does not see", :not_found, nil, "interested",
         "the event is not published, or gone"},
        {"a cancelled event", :cancelled, nil, "interested",
         "the event is cancelled, its post closed"},
        {"an event that took place", :took_place, nil, "interested",
         "the event takes no more interest, as it took place, is settling up or done"},
        {"a Person no longer on the roster", :published, {:ok, "80351110224678913"}, nil,
         "the Person is no longer on the event's roster"}
      ] do
    test "succeeds, logging why there is nothing to follow, for #{label}" do
      expected_line =
        "[info] Person #{@person_id}, who declared interest in event #{@event_id}, follows " <>
          "nothing: #{unquote(expected_why)}."

      stub(Bot.ServerMock, :get_event, fn @event_id, nil -> read(unquote(event_read)) end)

      stub(Bot.ServerMock, :get_person_discord_account, fn @person_id ->
        unquote(Macro.escape(account))
      end)

      stub(Bot.ServerMock, :get_personal_event_view, fn @event_id, @person_id ->
        {:ok,
         %PersonalEventView{
           person_id: @person_id,
           event: event(),
           participation_status: unquote(participation_status),
           roster: []
         }}
      end)

      # A cancelled event's post, closed and locked, is left as it is.
      stub(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, closed_post()} end)

      {result, log} =
        with_log(fn -> InterestDeclaredHandler.handle_event(interest_declared()) end)

      assert {result, log =~ expected_line} == {:ok, true}
    end
  end

  defp closed_post do
    %ForumPost{
      id: @post_id,
      owner_id: "1578564390074974320",
      name: "Picnic by the lake",
      applied_tag_ids: [],
      flags: 0,
      archived?: true,
      locked?: true
    }
  end

  # The event as the server answers a reader acting for no Person.
  defp read(:published), do: {:ok, event()}
  defp read(:cancelled), do: {:ok, %{event() | status: "cancelled"}}
  defp read(:took_place), do: {:ok, %{event() | status: "took_place"}}
  defp read(:not_found), do: {:error, :not_found}

  defp interest_declared do
    %InterestDeclared{
      id: "0193f1a2-7b3c-7def-8123-000000000001",
      event_id: @event_id,
      type: "InterestDeclared",
      occurred_at: ~U[2026-12-01 18:30:00Z],
      data: %InterestDeclaredData{event_id: @event_id, person_id: @person_id}
    }
  end

  # A published event whose post is recorded.
  defp event do
    %Event{
      event_id: @event_id,
      title: "Picnic by the lake",
      description: "Bring something to share.",
      status: "gauging_interest",
      mode: :call_for_interest,
      schedule: nil,
      discord_server_id: "1100000000000000001",
      forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id},
      organizers: []
    }
  end
end
