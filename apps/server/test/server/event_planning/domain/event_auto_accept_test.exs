defmodule Server.EventPlanning.Domain.EventAutoAcceptTest do
  use ExUnit.Case, async: true

  alias Server.EventPlanning.Domain.Ballot
  alias Server.EventPlanning.Domain.DateChosen
  alias Server.EventPlanning.Domain.DateOption
  alias Server.EventPlanning.Domain.DateOptionId
  alias Server.EventPlanning.Domain.DatePoll
  alias Server.EventPlanning.Domain.DatePollId
  alias Server.EventPlanning.Domain.Event
  alias Server.EventPlanning.Domain.EventDuration
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.EventScheduled
  alias Server.EventPlanning.Domain.PersonId
  alias Server.EventPlanning.Domain.Schedule
  alias Server.EventPlanning.Domain.TimeZone

  @poll_id DatePollId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a01")
  @event_id EventId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c")
  @organizer_id PersonId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b")
  @ana PersonId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d")
  @ben PersonId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5e")
  @cleo PersonId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5f")
  @saturday_id DateOptionId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a02")
  @sunday_id DateOptionId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a03")
  @saturday ~U[2027-06-12 16:00:00Z]
  @sunday ~U[2027-06-13 16:00:00Z]
  @deadline ~U[2027-06-09 16:00:00Z]
  @after_the_deadline ~U[2027-06-09 16:00:01Z]

  # Nobody acted, so neither domain event names a Person.
  test "schedules the event with the clear leader, recording DateChosen then EventScheduled, which name no Person" do
    poll = poll(ballots: [ballot(@ana, :no, :yes)])

    schedule = %Schedule{
      starts_at: @sunday,
      time_zone: TimeZone.new!("Europe/Paris"),
      duration: EventDuration.new!(180)
    }

    expected_event = %{event() | status: :scheduled, schedule: schedule, date_set: true}
    expected_poll = %{poll | chosen_option_id: @sunday_id}

    expected_recorded = [
      %DateChosen{
        event_id: @event_id,
        date_poll_id: @poll_id,
        option_id: @sunday_id,
        person_id: nil
      },
      %EventScheduled{event_id: @event_id, person_id: nil, schedule: schedule}
    ]

    assert Event.auto_accept(event(), poll, [@ana], @after_the_deadline) ==
             {:ok, expected_event, expected_poll, expected_recorded}
  end

  # Which option leads, and by how much, is the tally's to say; whose
  # ballots count, the roster's.
  for {label, ballots, roster, chosen} <- [
        {"the most participants available, over the most yes",
         [{@ana, :yes, :if_needed}, {@ben, :yes, :if_needed}, {@cleo, :no, :if_needed}],
         [@ana, @ben, @cleo], @sunday_id},
        {"the most yes, as many being available for both",
         [{@ana, :yes, :if_needed}, {@ben, :if_needed, :if_needed}], [@ana, @ben], @saturday_id},
        {"the most available on the roster, a lead that is only of those off it left out",
         [{@ana, :yes, :no}, {@ben, :yes, :no}, {@cleo, :no, :yes}], [@cleo], @sunday_id}
      ] do
    test "chooses the date option with #{label}" do
      ballots =
        for {person_id, saturday, sunday} <- unquote(Macro.escape(ballots)),
            do: ballot(person_id, saturday, sunday)

      roster = unquote(Macro.escape(roster))

      {:ok, scheduled, poll, _recorded} =
        Event.auto_accept(event(), poll(ballots: ballots), roster, @after_the_deadline)

      assert {scheduled.status, poll.chosen_option_id} ==
               {:scheduled, unquote(Macro.escape(chosen))}
    end
  end

  # The date is the organizers' to pick, the event picking a date still.
  # The deadline comes before every date option, so the leader's start has
  # passed only when the job runs late, the server having been down past
  # it: scheduling the event then would ask people to confirm a past date.
  for {label, auto_accept, ballots, roster, now} <- [
        {"a tie", true, [{@ana, :yes, :no}, {@ben, :no, :yes}], [@ana, @ben],
         @after_the_deadline},
        {"a poll nobody voted in", true, [], [@ana], @after_the_deadline},
        {"a poll with nobody available for any date option", true, [{@ana, :no, :no}], [@ana],
         @after_the_deadline},
        {"a poll whose ballots are all of people off the roster", true, [{@ana, :yes, :no}], [],
         @after_the_deadline},
        {"a clear leader with auto-accept off", false, [{@ana, :yes, :no}], [@ana],
         @after_the_deadline},
        {"a clear leader whose start has passed", true, [{@ana, :yes, :no}], [@ana],
         DateTime.add(@saturday, 1, :second)}
      ] do
    test "leaves #{label} to the organizers, choosing and recording nothing" do
      ballots =
        for {person_id, saturday, sunday} <- unquote(Macro.escape(ballots)),
            do: ballot(person_id, saturday, sunday)

      poll = poll(auto_accept: unquote(auto_accept), ballots: ballots)
      roster = unquote(Macro.escape(roster))
      now = unquote(Macro.escape(now))

      assert Event.auto_accept(event(), poll, roster, now) == {:ok, event(), poll, []}
    end
  end

  # A start at the current instant has not passed, as for a pick.
  test "chooses a clear leader that starts right now" do
    poll = poll(ballots: [ballot(@ana, :yes, :no)])

    {:ok, scheduled, _poll, _recorded} = Event.auto_accept(event(), poll, [@ana], @saturday)

    assert scheduled.status == :scheduled
  end

  # A set date or a cancel commits between the job's read of the poll and
  # its read of the event.
  for status <- [:scheduled, :cancelled] do
    test "refuses an event #{status} since, which no longer picks a date" do
      poll = poll(ballots: [ballot(@ana, :yes, :no)])

      assert Event.auto_accept(event(unquote(status)), poll, [@ana], @after_the_deadline) ==
               {:error, :not_picking_a_date}
    end
  end

  defp ballot(person_id, saturday, sunday),
    do: %Ballot{
      person_id: person_id,
      answers: [{@saturday_id, saturday}, {@sunday_id, sunday}]
    }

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

  # A poll its deadline just closed, before the close is stored.
  defp poll(overrides) do
    struct!(
      %DatePoll{
        id: @poll_id,
        event_id: @event_id,
        status: :closed,
        closed_reason: :deadline,
        opened_at: ~U[2026-12-06 12:00:00Z],
        deadline_at: @deadline,
        duration: EventDuration.new!(180),
        time_zone: TimeZone.new!("Europe/Paris"),
        bump_every_day: false,
        auto_accept: true,
        options: [
          %DateOption{id: @saturday_id, starts_at: @saturday},
          %DateOption{id: @sunday_id, starts_at: @sunday}
        ]
      },
      overrides
    )
  end
end
