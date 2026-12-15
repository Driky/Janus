defmodule Bot.Discord.Infrastructure.BallotHandlersTest do
  # The handlers of the two domain events a ballot records,
  # AvailabilitySubmitted for a first one and AvailabilityChanged for one
  # that replaces it, which have the status card's tally redrawn alike.
  #
  # Not async: the status card edits run under a fixed name.
  use ExUnit.Case, async: false

  import Bot.Test.ProcessLog
  import Bot.Test.StatusCardRedraws
  import Mox

  alias Bot.Discord.Domain.DatePoll
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventForumPost
  alias Bot.Discord.Infrastructure.AvailabilityChangedHandler
  alias Bot.Discord.Infrastructure.AvailabilitySubmittedHandler
  alias Bot.Discord.Infrastructure.DomainEventDispatcher
  alias Bot.Discord.Infrastructure.RosterChangedHandler
  alias Bot.Discord.Infrastructure.StatusCardEdits
  alias Janus.Client.AvailabilityChanged
  alias Janus.Client.AvailabilityChangedData
  alias Janus.Client.AvailabilitySubmitted
  alias Janus.Client.AvailabilitySubmittedData

  setup :set_mox_private
  setup :verify_on_exit!

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @date_poll_id "0193f1a2-7b3c-7def-8123-456789abcd01"
  @option_id "0193f1a2-7b3c-7def-8123-456789abcd02"
  @guild_id "1100000000000000001"
  @forum_id "1578694137836732426"
  @post_id "1578694137836750001"

  @handlers [
    {AvailabilitySubmittedHandler, :availability_submitted},
    {AvailabilityChangedHandler, :availability_changed}
  ]

  # A participant voted, or changed their vote: the status card edits
  # redraw the status card from the event as the server tallies its poll
  # now, with one Discord request, the edit, then read the event again to find it was not cancelled since.
  # Any other call fails the redraw, since the mocks have no other
  # expectation, and the edits log a failed redraw: the redraw must end
  # with nothing in their log.
  for {handler, ballot} <- @handlers do
    test "#{inspect(handler)} has the status card of the event's post redrawn with the tally the server gives, by its edit alone" do
      expected_options = "Sat 12 Jun 2027, 18:00 · <t:1812816000:f> · 1 yes · leads"
      reads_of_the_event = 2
      test_pid = self()
      task_supervisor = start_supervised!(Task.Supervisor)

      edits = start_supervised!({StatusCardEdits, edits_options(task_supervisor)})

      for mock <- [Bot.ServerMock, Bot.ForumsMock, Bot.ForumPostsMock],
          do: allow(mock, test_pid, edits)

      expect(Bot.ServerMock, :get_event, reads_of_the_event, fn @event_id, nil ->
        {:ok, event()}
      end)

      expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, message ->
        send(test_pid, {:redrawn, message})
        :ok
      end)

      {options, edits_log} =
        with_log_of([edits], fn ->
          unquote(handler).handle_event(domain_event(unquote(ballot)))
          assert_receive {:redrawn, %{embed: %{fields: [%{value: options} | _more]}}}
          await_redraws(task_supervisor)
          _state = :sys.get_state(edits)
          options
        end)

      assert {options, edits_log} == {expected_options, ""}
    end
  end

  # A lasting refusal (a permission taken from the bot, then given back)
  # fails the redraw after a ballot for good; whichever domain event
  # marks the card next redraws it from the event as it is then, so the
  # ballot missed shows with it.
  for {label, next_handler, next} <- [
        {"ballot", AvailabilityChangedHandler, :availability_changed},
        {"roster change", RosterChangedHandler, :roster_changed}
      ] do
    test "leaves a tally whose redraw failed to the next #{label}, whose redraw shows the latest one" do
      expected_options = "Sat 12 Jun 2027, 18:00 · <t:1812816000:f> · 2 yes · leads"
      test_pid = self()
      task_supervisor = start_supervised!(Task.Supervisor)
      edits = start_supervised!({StatusCardEdits, edits_options(task_supervisor, window: 1)})

      for mock <- [Bot.ServerMock, Bot.ForumsMock, Bot.ForumPostsMock],
          do: allow(mock, test_pid, edits)

      stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event()} end)

      expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message ->
        send(test_pid, :refused)
        {:error, :missing_permissions}
      end)

      {_result, failure_log} =
        with_log_of([edits], fn ->
          AvailabilitySubmittedHandler.handle_event(domain_event(:availability_submitted))
          assert_receive :refused
          await_redraws(task_supervisor)
          :sys.get_state(edits)
        end)

      stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event(2)} end)

      expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, message ->
        send(test_pid, {:redrawn, message})
        :ok
      end)

      unquote(next_handler).handle_event(domain_event(unquote(next)))

      assert_receive {:redrawn, %{embed: %{fields: [%{value: options} | _more]}}}
      await_redraws(task_supervisor)
      assert {failure_log =~ "Redrawing the status card", options} == {true, expected_options}
    end
  end

  # Not critical, as the RosterChanged handler is not: it only marks the
  # card, the redraw's failures are the status card edits' own, and the
  # next ballot or roster change redraws the tally whole. Marking never
  # fails, so no failure can be driven through the dispatcher: the
  # dispatcher's own rule is asked instead.
  for {handler, _ballot} <- @handlers do
    test "#{inspect(handler)} is not critical by the dispatcher's rule, so a failure would be moved past" do
      refute DomainEventDispatcher.critical?(unquote(handler))
    end
  end

  # The stream hands every domain event to every handler: each marks the
  # card for its own domain event alone, never twice for one ballot.
  for {handler, other} <- [
        {AvailabilitySubmittedHandler, :availability_changed},
        {AvailabilityChangedHandler, :availability_submitted}
      ] do
    test "#{inspect(handler)} leaves #{other} alone, drawing nothing" do
      test_pid = self()
      redraw = fn event_id, _missing_post -> send(test_pid, {:redrawing, event_id}) end
      task_supervisor = start_supervised!(Task.Supervisor)

      edits =
        start_supervised!({StatusCardEdits, edits_options(task_supervisor, redraw: redraw)})

      handled = unquote(handler).handle_event(domain_event(unquote(other)))
      _state = :sys.get_state(edits)

      assert {handled, Task.Supervisor.children(task_supervisor)} == {:ok, []}
      refute_received {:redrawing, _event_id}
    end
  end

  defp domain_event(:availability_submitted) do
    %AvailabilitySubmitted{
      id: "0193f1a2-7b3c-7def-8123-000000000007",
      type: "AvailabilitySubmitted",
      occurred_at: ~U[2026-12-09 10:00:00Z],
      data: %AvailabilitySubmittedData{
        event_id: @event_id,
        date_poll_id: @date_poll_id,
        person_id: "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"
      }
    }
  end

  defp domain_event(:availability_changed) do
    %AvailabilityChanged{
      id: "0193f1a2-7b3c-7def-8123-000000000008",
      type: "AvailabilityChanged",
      occurred_at: ~U[2026-12-09 10:01:00Z],
      data: %AvailabilityChangedData{
        event_id: @event_id,
        date_poll_id: @date_poll_id,
        person_id: "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"
      }
    }
  end

  defp domain_event(:roster_changed) do
    %Janus.Client.RosterChanged{
      id: "0193f1a2-7b3c-7def-8123-000000000004",
      type: "RosterChanged",
      occurred_at: ~U[2026-12-09 10:01:00Z],
      data: %Janus.Client.RosterChangedData{event_id: @event_id}
    }
  end

  # An event picking a date, `yes_count` participants having voted yes.
  defp event(yes_count \\ 1) do
    %Event{
      event_id: @event_id,
      title: "Picnic by the lake",
      description: "",
      status: "picking_a_date",
      mode: :call_for_interest,
      schedule: nil,
      date_poll: %DatePoll{
        date_poll_id: @date_poll_id,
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
        leader: {:clear_leader, @option_id}
      },
      discord_server_id: @guild_id,
      forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id}
    }
  end
end
