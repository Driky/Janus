defmodule Bot.Discord.Infrastructure.RosterChangedHandlerTest do
  # Not async: the status card edits run under a fixed name.
  use ExUnit.Case, async: false

  import Bot.Test.ProcessLog
  import Mox

  alias Bot.Discord.Domain.DatePoll
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventForumPost
  alias Bot.Discord.Infrastructure.DomainEventDispatcher
  alias Bot.Discord.Infrastructure.RosterChangedHandler
  alias Bot.Discord.Infrastructure.StatusCardEdits
  alias Janus.Client.RosterChanged
  alias Janus.Client.RosterChangedData

  setup :set_mox_private
  setup :verify_on_exit!

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @option_id "0193f1a2-7b3c-7def-8123-456789abcd02"
  @guild_id "1100000000000000001"
  @forum_id "1578694137836732426"
  @post_id "1578694137836750001"

  # The stream handles one stream message after the other, so a handler
  # that waited for the redraw would keep the changes that follow from
  # collapsing into it.
  test "hands the change to the status card edits, returning before the card is redrawn" do
    test_pid = self()

    redraw = fn event_id, _missing_post ->
      send(test_pid, {:redrawing, event_id})

      receive do
        :never -> :ok
      end
    end

    task_supervisor = start_supervised!(Task.Supervisor)
    start_supervised!({StatusCardEdits, edits_options(task_supervisor, redraw: redraw)})

    assert RosterChangedHandler.handle_event(roster_changed()) == :ok
    assert_receive {:redrawing, @event_id}
  end

  # The roster changed: the status card edits redraw the status card from
  # the event as the server counts it now, with one Discord request, the
  # edit, then read the event again to find it was not cancelled since.
  # Any other call fails the redraw, since the mocks have no other
  # expectation, and the edits log a failed redraw: the redraw must end
  # with nothing in their log.
  test "has the status card of the event's post redrawn with the count the server gives, by its edit alone" do
    expected_field = %{name: "Interested", value: "1"}
    reads_of_the_event = 2
    test_pid = self()
    task_supervisor = start_supervised!(Task.Supervisor)

    edits = start_supervised!({StatusCardEdits, edits_options(task_supervisor, [])})

    for mock <- [Bot.ServerMock, Bot.ForumsMock, Bot.ForumPostsMock],
        do: allow(mock, test_pid, edits)

    expect(Bot.ServerMock, :get_event, reads_of_the_event, fn @event_id, nil ->
      {:ok, event()}
    end)

    expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, message ->
      send(test_pid, {:redrawn, message})
      :ok
    end)

    {fields, edits_log} =
      with_log_of([edits], fn ->
        RosterChangedHandler.handle_event(roster_changed())
        assert_receive {:redrawn, %{embed: %{fields: fields}}}
        await_redraws(task_supervisor)
        _state = :sys.get_state(edits)
        fields
      end)

    assert {expected_field in fields, edits_log} == {true, ""}
  end

  # The server counts the ballots of the participants on the roster now:
  # one who withdraws keeps their ballot, uncounted, and has it counted
  # again when they come back, so each roster change redraws the tally.
  for {label, yes_count, leader, expected_tally} <- [
        {"without the ballot of a voter who left", 0, :none, "nobody yet"},
        {"with the ballot of a voter who came back", 1, {:clear_leader, @option_id},
         "1 yes · leads"}
      ] do
    test "has the tally redrawn #{label}" do
      picking = picking_a_date(unquote(yes_count), unquote(leader))

      expected_options =
        "Sat 12 Jun 2027, 18:00 · <t:1812816000:f> · " <> unquote(expected_tally)

      test_pid = self()
      task_supervisor = start_supervised!(Task.Supervisor)
      edits = start_supervised!({StatusCardEdits, edits_options(task_supervisor, [])})

      for mock <- [Bot.ServerMock, Bot.ForumsMock, Bot.ForumPostsMock],
          do: allow(mock, test_pid, edits)

      stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, picking} end)

      expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, message ->
        send(test_pid, {:redrawn, message})
        :ok
      end)

      RosterChangedHandler.handle_event(roster_changed())

      assert_receive {:redrawn, %{embed: %{fields: [%{value: options} | _more]}}}
      await_redraws(task_supervisor)
      assert options == expected_options
    end
  end

  # The redraw runs after the handler returned, so its failures are the
  # status card edits' own and marking the handler critical could not
  # catch them; the next roster change, a Refresh or a cancel redraws the
  # counts. Marking never fails (a cast, or a warning when the edits are
  # not running), so no failure of the handler can be driven through the
  # dispatcher: the dispatcher's own rule is asked instead, which reads a
  # handler that leaves critical?/0 out, or answers false, as not
  # critical, so a failure would be moved past.
  test "is not critical by the dispatcher's rule, so a failure would be moved past" do
    refute DomainEventDispatcher.critical?(RosterChangedHandler)
  end

  # The stream hands every domain event to every handler. InterestDeclared
  # and AttendanceConfirmed are each followed by a RosterChanged in the
  # same transaction, so redrawing on both would cost a click two edits of
  # the post: the card is redrawn on RosterChanged alone. ParticipationDeclined
  # has a handler of its own.
  for {label, domain_event} <- [
        {"InterestDeclared", :interest_declared},
        {"AttendanceConfirmed", :attendance_confirmed},
        {"ParticipationDeclined", :participation_declined},
        {"EventPublished", :event_published}
      ] do
    test "leaves #{label} alone, drawing nothing" do
      task_supervisor = start_supervised!(Task.Supervisor)
      edits = start_supervised!({StatusCardEdits, edits_options(task_supervisor, [])})
      attach_starts(edits)

      handled = RosterChangedHandler.handle_event(domain_event(unquote(domain_event)))
      _state = :sys.get_state(edits)

      assert {handled, started()} == {:ok, []}
    end
  end

  # Sends the test `{:started, event_id}` for each redraw `edits` start,
  # from their `:telemetry` event, emitted by the edits as they handle the
  # mark that starts it: once the test has waited for the edits to handle
  # what it sent them, every start is in its mailbox.
  defp attach_starts(edits) do
    handler_id = make_ref()
    test_process = self()

    :ok =
      :telemetry.attach(
        handler_id,
        StatusCardEdits.start_telemetry_event(),
        fn _name, _measurements, %{event_id: event_id}, _config ->
          if self() == edits, do: send(test_process, {:started, event_id})
        end,
        nil
      )

    on_exit(fn -> :telemetry.detach(handler_id) end)
  end

  # The events of the redraws started since the test last asked, in the
  # order they started.
  defp started do
    receive do
      {:started, event_id} -> [event_id | started()]
    after
      0 -> []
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
  # redraws under `task_supervisor`, with `changes`.
  defp edits_options(task_supervisor, changes) do
    Keyword.merge(
      [
        name: StatusCardEdits,
        task_supervisor: task_supervisor,
        window: 2_000,
        requests_per_second: 10,
        timeout: 15_000,
        discord_server_retention: 3_600_000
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

  defp domain_event(:attendance_confirmed) do
    %Janus.Client.AttendanceConfirmed{
      id: "0193f1a2-7b3c-7def-8123-000000000004",
      type: "AttendanceConfirmed",
      occurred_at: ~U[2026-12-09 10:00:00Z],
      data: %Janus.Client.AttendanceConfirmedData{
        event_id: @event_id,
        person_id: "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"
      }
    }
  end

  defp domain_event(:participation_declined) do
    %Janus.Client.ParticipationDeclined{
      id: "0193f1a2-7b3c-7def-8123-000000000005",
      type: "ParticipationDeclined",
      occurred_at: ~U[2026-12-09 10:00:00Z],
      data: %Janus.Client.ParticipationDeclinedData{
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

  # An event picking a date, one date option on its poll, with its tally.
  defp picking_a_date(yes_count, leader) do
    poll = %DatePoll{
      date_poll_id: "0193f1a2-7b3c-7def-8123-456789abcd01",
      status: "open",
      deadline_at: ~U[2027-06-09 16:00:00Z],
      duration_minutes: 180,
      time_zone: "Europe/Paris",
      bump_every_day: false,
      options: [
        %{
          option_id: @option_id,
          starts_at: ~U[2027-06-12 16:00:00Z],
          yes_count: yes_count,
          if_needed_count: 0
        }
      ],
      leader: leader
    }

    %{event() | status: "picking_a_date", date_poll: poll}
  end

  defp event do
    %Event{
      event_id: @event_id,
      title: "Picnic by the lake",
      description: "",
      status: "gauging_interest",
      mode: :call_for_interest,
      schedule: nil,
      discord_server_id: @guild_id,
      forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id},
      interested_count: 1
    }
  end
end
