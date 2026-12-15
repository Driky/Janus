defmodule Server.EventPlanning.Domain.EventPickDateTest do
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
  @other_id PersonId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5f")
  @saturday_id DateOptionId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a02")
  @sunday_id DateOptionId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a03")
  @replaced_poll_option_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a04"
  @saturday ~U[2027-06-12 16:00:00Z]
  @sunday ~U[2027-06-13 16:00:00Z]
  @now ~U[2027-06-01 12:00:00Z]

  # The organizers decide: the tally informs them and binds nobody, and a
  # poll closed with no date chosen waits for their pick.
  for {label, status, voted} <- [
        {"an open poll nobody voted in", :open, :nobody},
        {"an open poll whose tally leads elsewhere", :open, :for_saturday},
        {"a closed poll", :closed, :for_saturday}
      ] do
    test "schedules the event with a date option of #{label}, recording DateChosen then EventScheduled" do
      poll = poll(status: unquote(status), ballots: ballots(unquote(voted)))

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
          person_id: @organizer_id
        },
        %EventScheduled{event_id: @event_id, person_id: @organizer_id, schedule: schedule}
      ]

      assert Event.pick_date(event(), poll, @sunday_id.value, @organizer_id, @now) ==
               {:ok, expected_event, expected_poll, expected_recorded}
    end
  end

  # Checked in this order: who acts, then the event, then its poll.
  for {label, status, poll, person, reason} <- [
        {"a Person who does not organize the event, whatever its status", :draft, :none, :other,
         :not_an_organizer},
        {"a draft", :draft, :none, :organizer, :not_published},
        {"an event gauging interest on which no poll was opened", :gauging_interest, :none,
         :organizer, :no_poll},
        {"an event scheduled with no poll", :scheduled, :none, :organizer, :already_scheduled},
        {"an event scheduled after its poll", :scheduled, :current, :organizer,
         :already_scheduled},
        {"an event that took place", :took_place, :current, :organizer, :already_took_place},
        {"an event settling up", :settling_up, :current, :organizer, :already_took_place},
        {"a done event", :done, :current, :organizer, :already_took_place},
        {"a cancelled event", :cancelled, :current, :organizer, :already_cancelled}
      ] do
    test "refuses a pick on #{label}" do
      person_id = %{organizer: @organizer_id, other: @other_id}[unquote(person)]
      poll = %{none: nil, current: poll(status: :closed)}[unquote(poll)]

      assert Event.pick_date(event(unquote(status)), poll, @sunday_id.value, person_id, @now) ==
               {:error, unquote(reason)}
    end
  end

  # A dropdown drawn for a poll that another one replaced since names an
  # option the current poll does not have.
  for {label, option_id} <- [
        {"of another poll", @replaced_poll_option_id},
        {"that is no ID", "Sunday at six"}
      ] do
    test "refuses a date option #{label}, naming the field" do
      expected =
        {:error, {:invalid, [:option_id], "the date option is not one of the current poll's"}}

      assert Event.pick_date(event(), poll(), unquote(option_id), @organizer_id, @now) == expected
    end
  end

  # As a set date in the past is.
  test "refuses a date option whose start has passed" do
    just_after_saturday_started = ~U[2027-06-12 16:00:01Z]

    result =
      Event.pick_date(
        event(),
        poll(),
        @saturday_id.value,
        @organizer_id,
        just_after_saturday_started
      )

    assert result == {:error, :option_passed}
  end

  # A start at the current instant has not passed.
  test "takes a date option that starts right now" do
    {:ok, picked, _poll, _recorded} =
      Event.pick_date(event(), poll(), @saturday_id.value, @organizer_id, @saturday)

    assert picked.status == :scheduled
  end

  defp ballots(:nobody), do: []

  defp ballots(:for_saturday),
    do: [%Ballot{person_id: @other_id, answers: [{@saturday_id, :yes}, {@sunday_id, :no}]}]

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
        deadline_at: ~U[2027-06-09 16:00:00Z],
        duration: EventDuration.new!(180),
        time_zone: TimeZone.new!("Europe/Paris"),
        bump_every_day: false,
        options: [
          %DateOption{id: @saturday_id, starts_at: @saturday},
          %DateOption{id: @sunday_id, starts_at: @sunday}
        ]
      },
      overrides
    )
  end
end
