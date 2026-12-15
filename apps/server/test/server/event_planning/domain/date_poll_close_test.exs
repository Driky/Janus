defmodule Server.EventPlanning.Domain.DatePollCloseTest do
  use ExUnit.Case, async: true

  alias Server.EventPlanning.Domain.Ballot
  alias Server.EventPlanning.Domain.DateOption
  alias Server.EventPlanning.Domain.DateOptionId
  alias Server.EventPlanning.Domain.DatePoll
  alias Server.EventPlanning.Domain.DatePollClosed
  alias Server.EventPlanning.Domain.DatePollId
  alias Server.EventPlanning.Domain.Event
  alias Server.EventPlanning.Domain.EventDuration
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.PersonId
  alias Server.EventPlanning.Domain.TimeZone

  @poll_id DatePollId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a01")
  @event_id EventId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c")
  @organizer_id PersonId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b")
  @saturday_id DateOptionId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a02")
  @sunday_id DateOptionId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a03")
  @deadline ~U[2027-06-09 16:00:00Z]

  describe "close_at_deadline/2" do
    # No date is chosen: the event waits for its organizers.
    test "closes an open poll whose deadline has passed, by its deadline, choosing no date" do
      poll = poll()
      after_the_deadline = DateTime.add(@deadline, 1, :millisecond)

      expected_recorded = [
        %DatePollClosed{event_id: @event_id, date_poll_id: @poll_id, reason: :deadline}
      ]

      expected_poll = %{poll | status: :closed, closed_reason: :deadline, chosen_option_id: nil}

      assert DatePoll.close_at_deadline(poll, after_the_deadline) ==
               {:ok, expected_poll, expected_recorded}
    end

    # An instant at now has not passed, as an event's end at it has not.
    for {label, now} <- [
          {"at its deadline", @deadline},
          {"before its deadline", ~U[2027-06-09 15:59:59Z]}
        ] do
      test "refuses a poll #{label}" do
        now = unquote(Macro.escape(now))

        assert DatePoll.close_at_deadline(poll(), now) == {:error, :deadline_not_passed}
      end
    end

    # A poll closes once and for good, by whatever closed it first.
    test "refuses a poll closed already" do
      closed_early = poll(status: :closed, closed_reason: :organizer)
      after_the_deadline = DateTime.add(@deadline, 1, :hour)

      assert DatePoll.close_at_deadline(closed_early, after_the_deadline) == {:error, :not_open}
    end
  end

  describe "close_early/3" do
    # No date is chosen: the event waits for its organizers.
    test "closes the open poll of an event picking a date for one of its organizers, choosing no date" do
      poll = poll()

      expected_recorded = [
        %DatePollClosed{event_id: @event_id, date_poll_id: @poll_id, reason: :organizer}
      ]

      expected_poll = %{poll | status: :closed, closed_reason: :organizer, chosen_option_id: nil}

      assert DatePoll.close_early(event(), poll, @organizer_id) ==
               {:ok, expected_poll, expected_recorded}
    end
  end

  # Closing freezes which ballots count: one whose Person left the roster
  # since still counts, and one whose Person came back since does not.
  test "the tally of a closed poll counts the ballots counted when it closed, whatever the roster is now" do
    on_the_roster_then = PersonId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d")
    off_the_roster_then = PersonId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5e")
    roster_now = [off_the_roster_then]

    counted = %Ballot{
      person_id: on_the_roster_then,
      answers: [{@saturday_id, :yes}, {@sunday_id, :no}]
    }

    uncounted = %Ballot{
      person_id: off_the_roster_then,
      answers: [{@saturday_id, :no}, {@sunday_id, :yes}]
    }

    closed =
      poll(
        status: :closed,
        closed_reason: :deadline,
        ballots: [counted, uncounted],
        counted_at_close: [on_the_roster_then]
      )

    expected_tally = %{
      options: [
        %{option_id: @saturday_id, yes: 1, if_needed: 0},
        %{option_id: @sunday_id, yes: 0, if_needed: 0}
      ],
      leader: {:clear_leader, @saturday_id}
    }

    assert {DatePoll.tally(closed, roster_now), DatePoll.counted?(closed, counted, roster_now),
            DatePoll.counted?(closed, uncounted, roster_now)} == {expected_tally, true, false}
  end

  defp event(status \\ :picking_a_date) do
    %Event{
      id: @event_id,
      discord_server_id: nil,
      status: status,
      title: nil,
      description: nil,
      mode: :call_for_interest,
      schedule: nil,
      organizer_ids: [@organizer_id]
    }
  end

  defp poll(overrides \\ []) do
    struct!(
      %DatePoll{
        id: @poll_id,
        event_id: @event_id,
        status: :open,
        opened_at: ~U[2026-12-06 12:00:00Z],
        deadline_at: @deadline,
        duration: EventDuration.new!(180),
        time_zone: TimeZone.new!("Europe/Paris"),
        bump_every_day: false,
        options: [
          %DateOption{id: @saturday_id, starts_at: ~U[2027-06-12 16:00:00Z]},
          %DateOption{id: @sunday_id, starts_at: ~U[2027-06-13 16:00:00Z]}
        ]
      },
      overrides
    )
  end
end
