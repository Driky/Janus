defmodule Server.EventPlanning.Application.AutoAcceptAtDeadlineTest do
  # The poll deadline job on polls whose organizer chose auto-accept; what
  # it does to every poll is in close_date_polls_at_deadline_test.exs.
  use Server.DataCase, async: true

  import Ecto.Query
  import Server.EventVersionsFixture
  import Server.SnowflakeFixture

  alias Server.DomainEvents.OutboxRow
  alias Server.EventPlanning
  alias Server.EventPlanning.Application.CloseDatePollsAtDeadline
  alias Server.EventPlanning.Application.DraftEvent
  alias Server.EventPlanning.Application.OpenDatePoll
  alias Server.EventPlanning.Application.PublishEvent
  alias Server.EventPlanning.Domain.DateOptionId
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.ForumChannelsStubs
  alias Server.EventPlanning.Infrastructure.EctoDatePollRepository
  alias Server.EventPlanning.Infrastructure.EctoEventRepository
  alias Server.EventPlanning.Infrastructure.EctoParticipationRepository
  alias Server.EventPlanning.LateDatePollRepository
  alias Server.EventPlanning.LateEventRepository

  @now ~U[2026-12-06 12:00:00Z]
  @organizer_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"
  @ana "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d"
  @ben "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5e"
  @cleo "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5f"
  @batch_size 100
  # 18:00 in Paris, in summer.
  @saturday ~U[2027-06-12 16:00:00Z]
  @after_the_deadline ~U[2027-06-09 16:00:01Z]
  @closed_one %{closed: 1, failed: [], stopped_by: nil}

  # The schedule is numbered with its EventScheduled's version, the third
  # recorded: the bot asks to confirm for that one only. That the three
  # commit together, concurrent_writes_test.exs tells.
  test "closes a poll at its deadline and schedules its event with the clear leader, recording DatePollClosed, DateChosen and EventScheduled, the last two naming no Person" do
    %{event_id: event_id, poll_id: poll_id, options: [saturday, _sunday]} = picking!()
    voted!(event_id, @ana, [:yes, :no])
    {version_before, _recorded} = versions(event_id)

    expected_recorded = [
      {"DatePollClosed", version_before + 1,
       %{"event_id" => event_id, "date_poll_id" => poll_id, "reason" => "deadline"}},
      {"DateChosen", version_before + 2,
       %{
         "event_id" => event_id,
         "date_poll_id" => poll_id,
         "option_id" => saturday,
         "person_id" => nil
       }},
      {"EventScheduled", version_before + 3,
       %{
         "event_id" => event_id,
         "person_id" => nil,
         "schedule" => %{
           "starts_at" => DateTime.to_iso8601(@saturday),
           "time_zone" => "Europe/Paris",
           "duration_minutes" => 180
         }
       }}
    ]

    outcome = run()

    event = event(event_id)
    poll = current_poll(event_id)

    assert {outcome, recorded_since(event_id, version_before)} ==
             {@closed_one, expected_recorded}

    assert {event.status, event.schedule.starts_at, event.date_set, event.schedule_event_version} ==
             {:scheduled, @saturday, true, version_before + 3}

    assert {poll.status, poll.closed_reason, poll.chosen_option_id.value} ==
             {:closed, :deadline, saturday}
  end

  # The date is the organizers' to pick then, from a poll closed as any
  # other. The deadline comes before every date option, so the leader's
  # start has passed only when the server was down past it: the event is
  # never scheduled for a past date.
  for {label, auto_accept, votes, now} <- [
        {"a tie", true, [{@ana, [:yes, :no]}, {@ben, [:no, :yes]}], @after_the_deadline},
        {"no ballot", true, [], @after_the_deadline},
        {"nobody available for any date option", true, [{@ana, [:no, :no]}], @after_the_deadline},
        {"a clear leader and auto-accept off", false, [{@ana, [:yes, :no]}], @after_the_deadline},
        {"a clear leader whose start has passed", true, [{@ana, [:yes, :no]}],
         DateTime.add(@saturday, 1, :second)}
      ] do
    test "closes a poll with #{label} and chooses no date: only DatePollClosed is recorded" do
      %{event_id: event_id} = picking!(unquote(auto_accept))
      for {person_id, answers} <- unquote(votes), do: voted!(event_id, person_id, answers)

      outcome = run(now: unquote(Macro.escape(now)))

      poll = current_poll(event_id)

      assert {outcome, {poll.status, poll.closed_reason, poll.chosen_option_id},
              event(event_id).status, recorded_types(event_id)} ==
               {@closed_one, {:closed, :deadline, nil}, :picking_a_date, ["DatePollClosed"]}
    end
  end

  # Saturday leads with Ana and Ben, who both left: only Cleo counts.
  test "decides the clear leader from the ballots of the roster alone" do
    %{event_id: event_id, options: [_saturday, sunday]} = picking!()
    voted!(event_id, @ana, [:yes, :no])
    voted!(event_id, @ben, [:yes, :no])
    voted!(event_id, @cleo, [:no, :if_needed])
    {:ok, _declined} = EventPlanning.decline_participation(acting(event_id, @ana))
    {:ok, _withdrawn} = EventPlanning.withdraw_participation(acting(event_id, @ben))

    _outcome = run()

    assert current_poll(event_id).chosen_option_id.value == sunday
  end

  # A ballot or a change of the roster commits between the run's read and
  # its close, which freezes the tally with it: what is chosen, or left to
  # the organizers, is what that tally says.
  for {label, votes, competing, outcome} <- [
        {"a ballot that makes another date option lead", [{@ana, [:yes, :if_needed]}],
         {:vote, @ben, [:no, :yes]}, :sunday},
        {"a ballot changed for another date option", [{@ana, [:yes, :no]}],
         {:vote, @ana, [:no, :yes]}, :sunday},
        {"a ballot that makes a tie", [{@ana, [:yes, :no]}], {:vote, @ben, [:no, :yes]}, :tie},
        {"a ballot that breaks a tie", [{@ana, [:yes, :yes]}], {:vote, @ben, [:no, :yes]},
         :sunday},
        {"the first ballot", [], {:vote, @ben, [:no, :yes]}, :sunday},
        {"a decline that makes another date option lead",
         [{@ana, [:yes, :no]}, {@ben, [:yes, :no]}, {@cleo, [:no, :yes]}],
         {:decline, [@ana, @ben]}, :sunday},
        {"a decline that breaks a tie", [{@ana, [:yes, :no]}, {@cleo, [:no, :yes]}],
         {:decline, [@ana]}, :sunday}
      ] do
    test "decides again after #{label} between the run's read and its close" do
      %{event_id: event_id, options: [saturday, sunday]} = picking!()
      # On the roster from the start, so a ballot is all that competes.
      {:ok, _interested} = EventPlanning.declare_interest(acting(event_id, @ben))
      for {person_id, answers} <- unquote(votes), do: voted!(event_id, person_id, answers)
      compete!(fn -> commit!(event_id, unquote(Macro.escape(competing))) end)

      {expected_chosen, expected_leader} =
        case unquote(outcome) do
          :sunday -> {sunday, {:clear_leader, DateOptionId.new!(sunday)}}
          :tie -> {nil, {:tie, Enum.map([saturday, sunday], &DateOptionId.new!/1)}}
        end

      outcome = run(events: LateEventRepository, polls: LateDatePollRepository)

      {:ok, view} = EventPlanning.get_date_poll(acting(event_id, nil))
      chosen = view.poll.chosen_option_id && view.poll.chosen_option_id.value

      assert {outcome, chosen, view.tally.leader} ==
               {@closed_one, expected_chosen, expected_leader}
    end
  end

  defp run(options \\ []) do
    CloseDatePollsAtDeadline.run(
      Keyword.get(options, :events, EctoEventRepository),
      Keyword.get(options, :polls, EctoDatePollRepository),
      EctoParticipationRepository,
      Keyword.get(options, :now, @after_the_deadline),
      @batch_size
    )
  end

  defp acting(event_id, person_id), do: %{event_id: event_id, acting_person_id: person_id}

  # The Person on the roster, their ballot answering the poll's date
  # options in order.
  defp voted!(event_id, person_id, answers) do
    {:ok, _participation} = EventPlanning.declare_interest(acting(event_id, person_id))
    vote!(event_id, person_id, answers)
  end

  defp vote!(event_id, person_id, answers) do
    answers =
      Enum.zip_with(current_poll(event_id).options, answers, fn option, answer ->
        %{option_id: option.id.value, answer: answer}
      end)

    {:ok, _view} =
      event_id
      |> acting(person_id)
      |> Map.put(:answers, answers)
      |> EventPlanning.vote_on_date_poll()
  end

  # Commits `write` before the run's first store, whichever it is.
  defp compete!(write) do
    once = fn -> if Process.put(:competed?, true) == nil, do: write.() end
    :ok = LateEventRepository.compete_before_auto_accept(once)
    :ok = LateDatePollRepository.compete_before_close(once)
  end

  defp commit!(event_id, {:vote, person_id, answers}), do: vote!(event_id, person_id, answers)

  defp commit!(event_id, {:decline, person_ids}) do
    for person_id <- person_ids,
        do: {:ok, _declined} = EventPlanning.decline_participation(acting(event_id, person_id))
  end

  defp current_poll(event_id) do
    {:ok, poll} = EctoDatePollRepository.current(EventId.new!(event_id))
    poll
  end

  defp event(event_id) do
    {:ok, event} = EctoEventRepository.fetch(EventId.new!(event_id))
    event
  end

  defp recorded_since(event_id, version) do
    Repo.all(
      from row in OutboxRow,
        where: row.payload_event_id == ^event_id and row.event_version > ^version,
        order_by: [row.transaction_id, row.sequence],
        select: {row.type, row.event_version, row.payload}
    )
  end

  # What ended the vote: the types of what closed the poll and set the
  # date, in recorded order.
  defp recorded_types(event_id) do
    for {type, _version, _payload} <- recorded_since(event_id, 0),
        type in ["DatePollClosed", "DateChosen", "EventScheduled"],
        do: type
  end

  # A published call for interest with a poll open on it, auto-accept on
  # unless said otherwise: its ID, the poll's and its date options',
  # Saturday's then Sunday's.
  defp picking!(auto_accept \\ true) do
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

    event_id = draft.id.value

    {:ok, _published} =
      PublishEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        acting(event_id, @organizer_id),
        @now
      )

    stated_poll = %{
      options: [%{starts_at_local: "2027-06-12T18:00"}, %{starts_at_local: "2027-06-13T18:00"}],
      duration_minutes: 180,
      time_zone: "Europe/Paris",
      deadline_at_local: "2027-06-09T18:00",
      bump_every_day: false,
      auto_accept: auto_accept
    }

    {:ok, poll} =
      OpenDatePoll.run(
        EctoEventRepository,
        EctoDatePollRepository,
        %{event_id: event_id, acting_person_id: @organizer_id, poll: stated_poll},
        @now
      )

    %{event_id: event_id, poll_id: poll.id.value, options: Enum.map(poll.options, & &1.id.value)}
  end
end
