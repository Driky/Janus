defmodule Bot.Discord.Infrastructure.PlaceSetHandlerTest do
  # Not async: the status card edits run under a fixed name.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog
  import Mox

  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventForumPost
  alias Bot.Discord.Infrastructure.DomainEventDispatcher
  alias Bot.Discord.Infrastructure.PlaceSetHandler
  alias Bot.Discord.Infrastructure.StatusCardEdits
  alias Janus.Client.PlaceSet
  alias Janus.Client.PlaceSetData

  setup :set_mox_private
  setup :verify_on_exit!

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"
  @guild_id "1100000000000000001"
  @forum_id "1578694137836732426"
  @post_id "1578694137836750001"
  @place "The boathouse, north shore"

  # The place changed: the status card edits redraw the status card from
  # the event as the server gives it now, with one Discord request, the
  # edit, as for a change to the roster. Any other Discord call fails the
  # redraw, since the mocks have no other expectation.
  test "has the status card of the event's post redrawn with the place the server gives, by its edit alone" do
    expected_field = %{name: "Where", value: @place}
    test_pid = self()
    task_supervisor = start_supervised!(Task.Supervisor)

    edits = start_supervised!({StatusCardEdits, edits_options(task_supervisor)})

    for mock <- [Bot.ServerMock, Bot.ForumsMock, Bot.ForumPostsMock],
        do: allow(mock, test_pid, edits)

    expect(Bot.ServerMock, :get_event, 2, fn @event_id, nil -> {:ok, event()} end)

    expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, message ->
      send(test_pid, {:redrawn, message})
      :ok
    end)

    assert PlaceSetHandler.handle_event(place_set()) == :ok

    assert_receive {:redrawn, %{embed: %{fields: fields}}}
    await_redraws(task_supervisor)
    assert expected_field in fields
  end

  # Not critical, as the RosterChanged handler is not: it only marks the
  # card, the redraw's failures are the status card edits' own, and the
  # next change, a Refresh, a cancel or the archiving redraws the place.
  # Marking never fails, so no failure can be driven through the
  # dispatcher: the dispatcher's own rule is asked instead.
  test "is not critical by the dispatcher's rule, so a failure would be moved past" do
    refute DomainEventDispatcher.critical?(PlaceSetHandler)
  end

  # An organizer sets the place of a draft from its setup card, and a
  # draft has no post: the redraw reads the event as a reader acting for
  # no Person, which sees no draft, and draws nothing. The mocks have no
  # Discord expectation, so any Discord call would fail it.
  test "marks a draft's card harmlessly: its redraw draws nothing and logs no failure" do
    test_pid = self()
    task_supervisor = start_supervised!(Task.Supervisor)

    log =
      capture_log(fn ->
        edits = start_supervised!({StatusCardEdits, edits_options(task_supervisor)})

        for mock <- [Bot.ServerMock, Bot.ForumsMock, Bot.ForumPostsMock],
            do: allow(mock, test_pid, edits)

        expect(Bot.ServerMock, :get_event, fn @event_id, nil ->
          send(test_pid, :read)
          {:error, :not_found}
        end)

        assert PlaceSetHandler.handle_event(place_set()) == :ok
        assert_receive :read
        await_redraws(task_supervisor)
        _state = :sys.get_state(edits)
      end)

    refute log =~ "[error]"
    refute log =~ "[warning]"
  end

  # A bot behind on the stream reads a draft's PlaceSet once the draft is
  # published, before it handles its EventPublished: the event reads
  # published with no post recorded, and publishing's own handler draws
  # the post, so this redraw must not race it to create one. The server
  # mock answers one read only, and the mocks have no Discord
  # expectation: drawing the post would read again and call Discord,
  # which would fail the redraw, logged as an error.
  test "draws no post for an event read published with no post recorded, leaving it to publishing" do
    test_pid = self()
    task_supervisor = start_supervised!(Task.Supervisor)
    no_post = %{event() | forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: nil}}

    log =
      capture_log(fn ->
        edits = start_supervised!({StatusCardEdits, edits_options(task_supervisor)})

        for mock <- [Bot.ServerMock, Bot.ForumsMock, Bot.ForumPostsMock],
            do: allow(mock, test_pid, edits)

        expect(Bot.ServerMock, :get_event, fn @event_id, nil ->
          send(test_pid, :read)
          {:ok, no_post}
        end)

        assert PlaceSetHandler.handle_event(place_set()) == :ok
        assert_receive :read
        await_redraws(task_supervisor)
        _state = :sys.get_state(edits)
      end)

    refute log =~ "[error]"
    refute log =~ "[warning]"
  end

  # The stream hands every domain event to every handler. The status card
  # edits run, so a mark would start a redraw, which tells the test.
  for {label, domain_event} <- [
        {"RosterChanged", :roster_changed},
        {"EventPublished", :event_published}
      ] do
    test "leaves #{label} alone, marking no status card" do
      test_pid = self()
      task_supervisor = start_supervised!(Task.Supervisor)
      redraw = fn event_id, _missing_post -> send(test_pid, {:redrawing, event_id}) end

      edits =
        start_supervised!(
          {StatusCardEdits, Keyword.put(edits_options(task_supervisor), :redraw, redraw)}
        )

      assert PlaceSetHandler.handle_event(domain_event(unquote(domain_event))) == :ok
      _state = :sys.get_state(edits)
      await_redraws(task_supervisor)
      refute_received {:redrawing, _event_id}
    end
  end

  # Waits for every redraw under `task_supervisor` to end, so none calls
  # a mock once the test is over.
  defp await_redraws(task_supervisor) do
    for redraw <- Task.Supervisor.children(task_supervisor) do
      monitor = Process.monitor(redraw)
      assert_receive {:DOWN, ^monitor, :process, ^redraw, _reason}
    end
  end

  # The status card edits under their name, as the bot runs them, their
  # redraws under `task_supervisor`.
  defp edits_options(task_supervisor) do
    [
      name: StatusCardEdits,
      task_supervisor: task_supervisor,
      window: 2_000,
      requests_per_second: 10,
      timeout: 15_000,
      discord_server_retention: 3_600_000
    ]
  end

  defp domain_event(:roster_changed) do
    %Janus.Client.RosterChanged{
      id: "0193f1a2-7b3c-7def-8123-000000000004",
      type: "RosterChanged",
      occurred_at: ~U[2026-12-09 10:00:00Z],
      data: %Janus.Client.RosterChangedData{event_id: @event_id}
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

  defp place_set do
    %PlaceSet{
      id: "0193f1a2-7b3c-7def-8123-000000000005",
      type: "PlaceSet",
      occurred_at: ~U[2026-12-09 10:00:00Z],
      data: %PlaceSetData{event_id: @event_id, person_id: @person_id, place: @place}
    }
  end

  defp event do
    %Event{
      event_id: @event_id,
      title: "Picnic by the lake",
      description: "",
      status: "scheduled",
      mode: :call_for_interest,
      schedule: nil,
      place: @place,
      discord_server_id: @guild_id,
      forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id}
    }
  end
end
