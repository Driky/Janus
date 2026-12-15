defmodule Server.EventPlanning.Application.VoteOnDatePollTest do
  use Server.DataCase, async: true

  import Ecto.Query
  import Server.SnowflakeFixture

  alias Server.DomainEvents.OutboxRow
  alias Server.EventPlanning.Application.CloseDatePollsAtDeadline
  alias Server.EventPlanning.Application.DatePollView
  alias Server.EventPlanning.Application.DraftEvent
  alias Server.EventPlanning.Application.OpenDatePoll
  alias Server.EventPlanning.Application.PublishEvent
  alias Server.EventPlanning.Application.VoteOnDatePoll
  alias Server.EventPlanning.Domain.Ballot
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.ForumChannelsStubs
  alias Server.EventPlanning.Infrastructure.EctoDatePollRepository
  alias Server.EventPlanning.Infrastructure.EctoEventRepository
  alias Server.EventPlanning.Infrastructure.EctoParticipationRepository
  alias Server.EventPlanning.LateDatePollRepository

  @now ~U[2026-12-06 12:00:00Z]
  @organizer_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"
  @voter_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d"
  @stated_poll %{
    options: [%{starts_at_local: "2027-06-12T18:00"}, %{starts_at_local: "2027-06-13T18:00"}],
    duration_minutes: 180,
    time_zone: "Europe/Paris",
    deadline_at_local: "2027-06-09T18:00",
    bump_every_day: false
  }

  # The vote is decided on what was read, and stored only while it still
  # holds: a write that committed in between makes it decided again, as
  # if it came after that write, and nothing of the first decision is
  # recorded.
  for {label, competing_write, refusal} <- [
        {"a withdrawal of the voter", :withdraw, :not_on_roster},
        {"a decline of the voter", :decline, :not_on_roster},
        {"a cancel of the event", :cancel, :no_longer_open},
        {"the close of the poll at its deadline", :close, :poll_closed}
      ] do
    test "refuses a vote that #{label} overtook, recording nothing of it" do
      %{event_id: event_id, options: options} = picking!()
      interested!(event_id)
      competing_write = unquote(competing_write)

      LateDatePollRepository.compete_before_cast(fn -> compete(competing_write, event_id) end)

      result = vote(LateDatePollRepository, event_id, Enum.map(options, &{&1, :yes}))

      assert {result, votes_recorded(), ballots(event_id)} ==
               {{:error, unquote(refusal)}, [], []}
    end
  end

  # A change overtaken the same way leaves the ballot cast before whole.
  for {label, competing_write, refusal} <- [
        {"a withdrawal of the voter", :withdraw, :not_on_roster},
        {"a decline of the voter", :decline, :not_on_roster},
        {"a cancel of the event", :cancel, :no_longer_open},
        {"the close of the poll at its deadline", :close, :poll_closed}
      ] do
    test "refuses a change of ballot that #{label} overtook, keeping the ballot cast before" do
      %{event_id: event_id, options: [saturday, sunday]} = picking!()
      interested!(event_id)
      competing_write = unquote(competing_write)

      {:ok, _view} = vote(EctoDatePollRepository, event_id, [{saturday, :yes}, {sunday, :no}])
      cast_before = ballots(event_id)
      LateDatePollRepository.compete_before_cast(fn -> compete(competing_write, event_id) end)

      result = vote(LateDatePollRepository, event_id, [{saturday, :no}, {sunday, :yes}])

      assert {result, votes_recorded(), ballots(event_id)} ==
               {{:error, unquote(refusal)}, ["AvailabilitySubmitted"], cast_before}
    end
  end

  # Two votes of one Person racing: the second, decided as a first ballot,
  # is decided again as a change of the ballot the first stored.
  test "decides a first ballot again as a change when another vote of the Person overtook it" do
    %{event_id: event_id, options: [saturday, sunday]} = picking!()
    interested!(event_id)

    LateDatePollRepository.compete_before_cast(fn ->
      {:ok, _view} = vote(EctoDatePollRepository, event_id, [{saturday, :yes}, {sunday, :yes}])
    end)

    {:ok, %DatePollView{own_ballot: %Ballot{answers: answers}}} =
      vote(LateDatePollRepository, event_id, [{saturday, :no}, {sunday, :yes}])

    assert {Enum.map(answers, &elem(&1, 1)), votes_recorded()} ==
             {[:no, :yes], ["AvailabilitySubmitted", "AvailabilityChanged"]}
  end

  test "records nothing for the same answers another vote of the Person stored first" do
    %{event_id: event_id, options: [saturday, sunday]} = picking!()
    interested!(event_id)
    answers = [{saturday, :yes}, {sunday, :no}]

    LateDatePollRepository.compete_before_cast(fn ->
      {:ok, _view} = vote(EctoDatePollRepository, event_id, answers)
    end)

    {:ok, %DatePollView{}} = vote(LateDatePollRepository, event_id, answers)

    assert votes_recorded() == ["AvailabilitySubmitted"]
  end

  defp compete(:withdraw, event_id),
    do: {:ok, _participation} = Server.EventPlanning.withdraw_participation(input(event_id))

  defp compete(:decline, event_id),
    do: {:ok, _participation} = Server.EventPlanning.decline_participation(input(event_id))

  defp compete(:cancel, event_id),
    do:
      {:ok, _event} =
        Server.EventPlanning.cancel_event(%{event_id: event_id, acting_person_id: @organizer_id})

  defp compete(:close, _event_id) do
    after_the_deadline = ~U[2027-06-09 16:00:01Z]

    %{closed: 1} =
      CloseDatePollsAtDeadline.run(EctoDatePollRepository, after_the_deadline, 100)
  end

  defp input(event_id), do: %{event_id: event_id, acting_person_id: @voter_id}

  defp vote(polls, event_id, answers),
    do:
      VoteOnDatePoll.run(EctoEventRepository, polls, EctoParticipationRepository, %{
        event_id: event_id,
        acting_person_id: @voter_id,
        answers: for({option_id, answer} <- answers, do: %{option_id: option_id, answer: answer})
      })

  defp interested!(event_id),
    do: {:ok, _participation} = Server.EventPlanning.declare_interest(input(event_id))

  defp votes_recorded,
    do:
      Repo.all(
        from row in OutboxRow,
          where: row.type in ["AvailabilitySubmitted", "AvailabilityChanged"],
          order_by: [row.transaction_id, row.sequence],
          select: row.type
      )

  defp ballots(event_id) do
    {:ok, poll} = EctoDatePollRepository.current(EventId.new!(event_id))
    poll.ballots
  end

  # A published call for interest with a poll open on it, and the IDs of
  # its date options.
  defp picking! do
    {:ok, draft, :drafted} =
      DraftEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        %{
          acting_person_id: @organizer_id,
          idempotency_key: "discord-interaction:" <> unique_snowflake(),
          discord_server_id: "1100000000000000001",
          title: "Picnic by the lake",
          description: "Bring something to share.",
          mode: "call_for_interest",
          schedule: nil
        },
        @now
      )

    {:ok, _published} =
      PublishEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        %{event_id: draft.id.value, acting_person_id: @organizer_id},
        @now
      )

    {:ok, poll} =
      OpenDatePoll.run(
        EctoEventRepository,
        EctoDatePollRepository,
        %{event_id: draft.id.value, acting_person_id: @organizer_id, poll: @stated_poll},
        @now
      )

    %{event_id: draft.id.value, options: Enum.map(poll.options, & &1.id.value)}
  end
end
