defmodule Server.EventPlanning.Domain.DatePollVoteTest do
  use ExUnit.Case, async: true

  alias Server.EventPlanning.Domain.AvailabilityChanged
  alias Server.EventPlanning.Domain.AvailabilitySubmitted
  alias Server.EventPlanning.Domain.Ballot
  alias Server.EventPlanning.Domain.DateOption
  alias Server.EventPlanning.Domain.DateOptionId
  alias Server.EventPlanning.Domain.DatePoll
  alias Server.EventPlanning.Domain.DatePollId
  alias Server.EventPlanning.Domain.Event
  alias Server.EventPlanning.Domain.EventDuration
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.Participation
  alias Server.EventPlanning.Domain.PersonId
  alias Server.EventPlanning.Domain.TimeZone

  @event_id EventId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c")
  @poll_id DatePollId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a01")
  @saturday_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a02"
  @sunday_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a03"
  @monday_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a04"
  @voter PersonId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4b01")
  @other_voter PersonId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4b02")
  @third_voter PersonId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4b03")

  describe "vote/5" do
    # The first ballot a Person casts records AvailabilitySubmitted, and
    # holds one answer per date option, in the order of the poll's options
    # whatever order they were given in.
    test "takes the first ballot of a participant on the roster" do
      answers = [answer(@sunday_id, :no), answer(@saturday_id, :yes)]

      assert DatePoll.vote(picking(), poll(), interested(@voter), @voter, answers) ==
               {:ok,
                %Ballot{
                  person_id: @voter,
                  answers: [{option_id(@saturday_id), :yes}, {option_id(@sunday_id), :no}]
                },
                [
                  %AvailabilitySubmitted{
                    event_id: @event_id,
                    date_poll_id: @poll_id,
                    person_id: @voter
                  }
                ]}
    end

    # A ballot of no to every option, the dropdown submitted with nothing
    # selected, is a ballot all the same: the Person has voted.
    test "takes a ballot of no to every date option as a vote" do
      answers = [answer(@saturday_id, :no), answer(@sunday_id, :no)]

      assert {:ok, %Ballot{}, [%AvailabilitySubmitted{}]} =
               DatePoll.vote(picking(), poll(), going(@voter), @voter, answers)
    end

    # A different ballot replaces the one cast before, whole, and records
    # AvailabilityChanged; the same answers again record nothing.
    test "replaces a ballot cast before, recording AvailabilityChanged" do
      before = ballot(@voter, yes: [@saturday_id])
      answers = [answer(@saturday_id, :no), answer(@sunday_id, :if_needed)]

      assert {:ok, %Ballot{answers: [{_saturday, :no}, {_sunday, :if_needed}]},
              [
                %AvailabilityChanged{
                  event_id: @event_id,
                  date_poll_id: @poll_id,
                  person_id: @voter
                }
              ]} =
               DatePoll.vote(
                 picking(),
                 poll(ballots: [before]),
                 interested(@voter),
                 @voter,
                 answers
               )
    end

    test "records nothing for the same answers again" do
      before = ballot(@voter, yes: [@saturday_id])
      answers = [answer(@sunday_id, :no), answer(@saturday_id, :yes)]

      assert DatePoll.vote(
               picking(),
               poll(ballots: [before]),
               interested(@voter),
               @voter,
               answers
             ) ==
               {:ok, before, []}
    end

    # The refusals come in this order, each case breaking every rule
    # after its own too, so the first one is named.
    test "refuses a draft first" do
      assert DatePoll.vote(event(:draft), nil, nil, @voter, []) == {:error, :not_published}
    end

    for status <- [:took_place, :settling_up, :done, :cancelled] do
      test "refuses an event that is #{status} as no longer open" do
        assert DatePoll.vote(event(unquote(status)), poll(status: :closed), nil, @voter, []) ==
                 {:error, :no_longer_open}
      end
    end

    for status <- [:gauging_interest, :scheduled] do
      test "refuses an event #{status} with no poll ever opened" do
        assert DatePoll.vote(event(unquote(status)), nil, nil, @voter, []) == {:error, :no_poll}
      end
    end

    test "refuses a closed poll" do
      assert DatePoll.vote(picking(), poll(status: :closed), nil, @voter, []) ==
               {:error, :poll_closed}
    end

    # The poll of an event scheduled since takes no vote, whatever its
    # stored status says.
    test "refuses the poll of an event no longer picking a date" do
      assert DatePoll.vote(event(:scheduled), poll(), nil, @voter, []) == {:error, :poll_closed}
    end

    for {label, participation} <- [
          {"no participation", nil},
          {"a Declined one", :declined},
          {"a Withdrawn one", :withdrawn}
        ] do
      # The ballot names a date option of another poll too: being on the
      # roster is checked first.
      test "refuses a Person with #{label} as not on the roster" do
        participation = participation(@voter, unquote(participation))
        answers = [answer(@saturday_id, :yes), answer(@monday_id, :no)]

        assert DatePoll.vote(picking(), poll(), participation, @voter, answers) ==
                 {:error, :not_on_roster}
      end
    end

    test "refuses an answer to a date option that is not the poll's, naming it" do
      answers = [answer(@saturday_id, :yes), answer(@monday_id, :no), answer(@sunday_id, :no)]

      assert {:error, {:invalid, [:answers, 1, :option_id], _message}} =
               DatePoll.vote(picking(), poll(), interested(@voter), @voter, answers)
    end

    test "refuses an option ID that is no DateOptionId, naming it" do
      answers = [answer("not-an-id", :yes), answer(@saturday_id, :no), answer(@sunday_id, :no)]

      assert {:error, {:invalid, [:answers, 0, :option_id], _message}} =
               DatePoll.vote(picking(), poll(), interested(@voter), @voter, answers)
    end

    test "refuses a date option answered twice, naming the second answer" do
      answers = [answer(@saturday_id, :yes), answer(@sunday_id, :no), answer(@saturday_id, :no)]

      assert {:error, {:invalid, [:answers, 2, :option_id], _message}} =
               DatePoll.vote(picking(), poll(), interested(@voter), @voter, answers)
    end

    test "refuses a ballot that leaves out a date option of the poll" do
      assert {:error, {:invalid, [:answers], _message}} =
               DatePoll.vote(picking(), poll(), interested(@voter), @voter, [
                 answer(@saturday_id, :yes)
               ])
    end
  end

  describe "tally/2" do
    # Nobody available, a poll with no ballot included, has no leader.
    test "has no leader with no ballot" do
      assert DatePoll.tally(poll(), [@voter]) == %{
               options: [
                 %{option_id: option_id(@saturday_id), yes: 0, if_needed: 0},
                 %{option_id: option_id(@sunday_id), yes: 0, if_needed: 0}
               ],
               leader: :none
             }
    end

    test "has no leader while nobody is available" do
      ballots = [ballot(@voter, [])]

      assert %{leader: :none} = DatePoll.tally(poll(ballots: ballots), [@voter])
    end

    # Available first: 1 yes and 2 if needed beats 2 yes.
    test "ranks by participants available, then by yes" do
      ballots = [
        ballot(@voter, yes: [@saturday_id, @sunday_id]),
        ballot(@other_voter, yes: [@saturday_id], if_needed: [@sunday_id]),
        ballot(@third_voter, if_needed: [@sunday_id])
      ]

      assert DatePoll.tally(poll(ballots: ballots), [@voter, @other_voter, @third_voter]) == %{
               options: [
                 %{option_id: option_id(@saturday_id), yes: 2, if_needed: 0},
                 %{option_id: option_id(@sunday_id), yes: 1, if_needed: 2}
               ],
               leader: {:clear_leader, option_id(@sunday_id)}
             }
    end

    test "breaks a tie on participants available by yes" do
      ballots = [
        ballot(@voter, yes: [@saturday_id], if_needed: [@sunday_id]),
        ballot(@other_voter, yes: [@saturday_id, @sunday_id])
      ]

      assert %{leader: {:clear_leader, leader}} =
               DatePoll.tally(poll(ballots: ballots), [@voter, @other_voter])

      assert leader == option_id(@saturday_id)
    end

    test "calls options equal on both counts a tie, in the order of the options" do
      ballots = [
        ballot(@voter, yes: [@saturday_id]),
        ballot(@other_voter, yes: [@sunday_id])
      ]

      assert %{leader: {:tie, [first, second]}} =
               DatePoll.tally(poll(ballots: ballots), [@voter, @other_voter])

      assert {first, second} == {option_id(@saturday_id), option_id(@sunday_id)}
    end

    # A ballot counts only while its Person is on the roster.
    test "leaves out the ballot of a Person off the roster" do
      ballots = [ballot(@voter, yes: [@saturday_id]), ballot(@other_voter, yes: [@sunday_id])]

      assert %{
               options: [%{yes: 1}, %{yes: 0}],
               leader: {:clear_leader, leader}
             } = DatePoll.tally(poll(ballots: ballots), [@voter])

      assert leader == option_id(@saturday_id)
      assert DatePoll.counted?(poll(), Enum.at(ballots, 0), [@voter])
      refute DatePoll.counted?(poll(), Enum.at(ballots, 1), [@voter])
    end
  end

  defp answer(option_id, answer), do: %{option_id: option_id, answer: answer}

  defp option_id(id), do: DateOptionId.new!(id)

  defp ballot(person_id, answers) do
    yes = Keyword.get(answers, :yes, [])
    if_needed = Keyword.get(answers, :if_needed, [])

    %Ballot{
      person_id: person_id,
      answers:
        for id <- [@saturday_id, @sunday_id] do
          cond do
            id in yes -> {option_id(id), :yes}
            id in if_needed -> {option_id(id), :if_needed}
            true -> {option_id(id), :no}
          end
        end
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
          %DateOption{id: option_id(@saturday_id), starts_at: ~U[2027-06-12 16:00:00Z]},
          %DateOption{id: option_id(@sunday_id), starts_at: ~U[2027-06-13 16:00:00Z]}
        ]
      },
      overrides
    )
  end

  defp picking, do: event(:picking_a_date)

  defp event(status) do
    %Event{
      id: @event_id,
      discord_server_id: nil,
      status: status,
      title: nil,
      description: nil,
      mode: :call_for_interest,
      schedule: nil,
      organizer_ids: []
    }
  end

  defp interested(person_id), do: participation(person_id, :interested)
  defp going(person_id), do: participation(person_id, :going)

  defp participation(_person_id, nil), do: nil

  defp participation(person_id, status),
    do: %Participation{event_id: @event_id, person_id: person_id, status: status}
end
