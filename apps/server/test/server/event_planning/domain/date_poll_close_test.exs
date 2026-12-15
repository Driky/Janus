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
  @other_id PersonId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5f")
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

  describe "close_early/4" do
    # No date is chosen: the event waits for its organizers.
    test "closes the open poll of an event picking a date for one of its organizers, choosing no date" do
      poll = poll()

      expected_recorded = [
        %DatePollClosed{event_id: @event_id, date_poll_id: @poll_id, reason: :organizer}
      ]

      expected_poll = %{poll | status: :closed, closed_reason: :organizer, chosen_option_id: nil}

      assert DatePoll.close_early(event(), poll, @poll_id.value, @organizer_id) ==
               {:ok, expected_poll, expected_recorded}
    end

    # Checked in this order: who acts, then the event, then its poll.
    for {label, status, poll, person, reason} <- [
          {"a Person who does not organize the event, whatever its poll", :draft, :none, :other,
           :not_an_organizer},
          {"a Person who does not organize the event, its poll closed already", :picking_a_date,
           :closed, :other, :not_an_organizer},
          {"a draft", :draft, :none, :organizer, :not_published},
          {"an event gauging interest on which no poll was opened", :gauging_interest, :none,
           :organizer, :no_poll},
          {"an event scheduled without a poll", :scheduled, :none, :organizer, :no_poll}
        ] do
      test "refuses #{label}" do
        person_id = %{organizer: @organizer_id, other: @other_id}[unquote(person)]
        poll = %{none: nil, closed: poll(status: :closed)}[unquote(poll)]

        assert DatePoll.close_early(event(unquote(status)), poll, @poll_id.value, person_id) ==
                 {:error, unquote(reason)}
      end
    end

    # The organizer meant the poll they saw, which another one replaced: the
    # current one is theirs to close only once they have seen it.
    for {label, status, person, reason} <- [
          {"open", :open, :organizer, :poll_changed},
          {"closed too", :closed, :organizer, :poll_changed},
          {"open, for a Person who does not organize the event", :open, :other, :not_an_organizer}
        ] do
      test "refuses a poll that is not the event's current one, the current one #{label}, as #{reason}" do
        replaced_id = "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a00"
        person_id = %{organizer: @organizer_id, other: @other_id}[unquote(person)]
        current = poll(status: unquote(status))

        assert DatePoll.close_early(event(), current, replaced_id, person_id) ==
                 {:error, unquote(reason)}
      end
    end

    # A card drawn before, or the second of two clicks: whatever closed
    # the poll first stays why it closed.
    for closed_reason <- [:deadline, :organizer, :pick, :set_date, :cancel] do
      test "answers a poll closed already, reason #{closed_reason}, as it is, recording nothing" do
        closed = poll(status: :closed, closed_reason: unquote(closed_reason))

        assert DatePoll.close_early(event(), closed, @poll_id.value, @organizer_id) ==
                 {:ok, closed, []}
      end
    end

    # A server older than the close by a set date or a cancel, serving
    # during a rolling deploy, moves the event on and leaves its poll stored
    # open: that ended the vote, not this organizer.
    for status <- [:scheduled, :took_place, :settling_up, :done, :cancelled] do
      test "answers the poll of an event that is #{status} as it is, recording nothing" do
        left_open = poll()

        assert DatePoll.close_early(
                 event(unquote(status)),
                 left_open,
                 @poll_id.value,
                 @organizer_id
               ) ==
                 {:ok, left_open, []}
      end
    end
  end

  describe "close_with_event/2" do
    # The date set need not be one of its options, and a cancelled event has
    # none: no date option is chosen.
    for reason <- [:set_date, :cancel] do
      test "closes an open poll by its event's #{reason}, choosing no date option" do
        poll = poll()
        reason = unquote(reason)

        expected_recorded = [
          %DatePollClosed{event_id: @event_id, date_poll_id: @poll_id, reason: reason}
        ]

        expected_poll = %{poll | status: :closed, closed_reason: reason, chosen_option_id: nil}

        assert DatePoll.close_with_event(poll, reason) == {expected_poll, expected_recorded}
      end
    end

    # A poll closes once and for good, and an event gauging interest has
    # none to close.
    for {label, poll_status} <- [{"a poll closed already", :closed}, {"no poll", :none}] do
      test "closes nothing given #{label}, recording nothing" do
        poll =
          %{closed: poll(status: :closed, closed_reason: :deadline), none: nil}[
            unquote(poll_status)
          ]

        assert DatePoll.close_with_event(poll, :set_date) == {nil, []}
      end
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
