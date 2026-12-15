defmodule Server.EventPlanning.Application.CloseDatePollsAtDeadlineTest do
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
  alias Server.EventPlanning.Application.SetDate
  alias Server.EventPlanning.Domain.DomainError
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.FailingDatePollRepository
  alias Server.EventPlanning.ForumChannelsStubs
  alias Server.EventPlanning.Infrastructure.DatePollRecord
  alias Server.EventPlanning.Infrastructure.EctoDatePollRepository
  alias Server.EventPlanning.Infrastructure.EctoEventRepository
  alias Server.EventPlanning.Infrastructure.EctoParticipationRepository
  alias Server.EventPlanning.Infrastructure.EventRecord
  alias Server.EventPlanning.LateDatePollRepository

  @now ~U[2026-12-06 12:00:00Z]
  @organizer_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"
  @voter_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d"
  @other_voter_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5e"
  @batch_size 100
  # 18:00 in Paris, in summer.
  @deadline_at_local "2027-06-09T18:00"
  @later_deadline_at_local "2027-06-09T19:00"
  @deadline ~U[2027-06-09 16:00:00Z]
  @after_the_deadline ~U[2027-06-09 16:00:01Z]
  @after_both_deadlines ~U[2027-06-09 17:00:01Z]

  # The close and its domain event commit together, and no date is chosen:
  # the event waits for its organizers.
  test "closes an open poll whose deadline has passed, recording DatePollClosed, its event still picking a date" do
    %{event_id: event_id, poll_id: poll_id} = picking!()
    {version_before, _recorded} = versions(event_id)

    expected_recorded = [
      %{"event_id" => event_id, "date_poll_id" => poll_id, "reason" => "deadline"}
    ]

    expected_version = version_before + 1

    outcome = run(EctoDatePollRepository, @after_the_deadline)

    poll = current_poll(event_id)
    {version, recorded_versions} = versions(event_id)

    assert {outcome, {poll.status, poll.closed_reason, poll.chosen_option_id},
            event_status(event_id), recorded(), {version, List.last(recorded_versions)}} ==
             {%{closed: 1, failed: [], stopped_by: nil}, {:closed, :deadline, nil},
              :picking_a_date, expected_recorded, {expected_version, expected_version}}
  end

  test "refuses a vote on a poll its deadline closed, recording nothing" do
    %{event_id: event_id, options: options} = picking!()
    interested!(event_id, @voter_id)
    %{closed: 1} = run(EctoDatePollRepository, @after_the_deadline)

    result = vote(event_id, @voter_id, Enum.map(options, &{&1, :yes}))

    assert {result, current_poll(event_id).ballots, votes_recorded()} ==
             {{:error, :poll_closed}, [], 0}
  end

  # Closing freezes the tally: a voter who leaves the roster afterwards
  # still counts, and one who comes back to it does not.
  test "freezes which ballots the tally counts to those of the roster as the poll closes" do
    %{event_id: event_id, options: [saturday, sunday]} = picking!()
    interested!(event_id, @voter_id)
    interested!(event_id, @other_voter_id)
    {:ok, _view} = vote(event_id, @voter_id, [{saturday, :yes}, {sunday, :no}])
    {:ok, _view} = vote(event_id, @other_voter_id, [{saturday, :no}, {sunday, :yes}])
    {:ok, _declined} = EventPlanning.decline_participation(acting(event_id, @other_voter_id))

    %{closed: 1} = run(EctoDatePollRepository, @after_the_deadline)
    {:ok, _declined} = EventPlanning.decline_participation(acting(event_id, @voter_id))
    interested!(event_id, @other_voter_id)

    {:ok, view} = EventPlanning.get_date_poll(acting(event_id, nil))

    assert {Enum.map(view.tally.options, &{&1.yes, &1.if_needed}),
            Enum.map(view.counted, & &1.value)} == {[{1, 0}, {0, 0}], [@voter_id]}
  end

  # The roster the poll closes with is the one stored as it closes, not
  # the one a run read it with: a voter who declined in between does not
  # count.
  test "leaves out of the frozen tally a voter who left the roster between the run's read and its close" do
    %{event_id: event_id, options: options} = picking!()
    interested!(event_id, @voter_id)
    {:ok, _view} = vote(event_id, @voter_id, Enum.map(options, &{&1, :yes}))

    :ok =
      LateDatePollRepository.compete_before_close(fn ->
        {:ok, _declined} = EventPlanning.decline_participation(acting(event_id, @voter_id))
      end)

    outcome = run(LateDatePollRepository, @after_the_deadline)
    {:ok, view} = EventPlanning.get_date_poll(acting(event_id, nil))

    assert {outcome.closed, view.counted, view.tally.leader} == {1, [], :none}
  end

  # An instant at now has not passed, as an event's end at it has not.
  for {label, now} <- [
        {"at its deadline", @deadline},
        {"before its deadline", ~U[2027-06-09 15:59:59Z]}
      ] do
    test "leaves a poll #{label} open, recording nothing" do
      %{event_id: event_id} = picking!()

      outcome = run(EctoDatePollRepository, unquote(Macro.escape(now)))

      assert {outcome, current_poll(event_id).status, recorded()} ==
               {%{closed: 0, failed: [], stopped_by: nil}, :open, []}
    end
  end

  test "leaves a poll it closed before as it is, recording nothing more" do
    %{event_id: event_id} = picking!()
    %{closed: 1} = run(EctoDatePollRepository, @after_the_deadline)

    outcome = run(EctoDatePollRepository, @after_both_deadlines)

    assert {outcome, current_poll(event_id).closed_reason, length(recorded())} ==
             {%{closed: 0, failed: [], stopped_by: nil}, :deadline, 1}
  end

  # A server older than the close by a set date or a cancel leaves the poll
  # open on an event it schedules or cancels, as during a rolling deploy or
  # after a rollback. The deadline did not end that vote, so the job
  # records nothing about it.
  for status <- [:scheduled, :cancelled] do
    test "leaves alone the poll an older server left open on an event it left #{status}, recording nothing" do
      %{event_id: event_id} = picking!()
      move_on_leaving_the_poll_open!(event_id, unquote(status))

      outcome = run(EctoDatePollRepository, @after_the_deadline)

      assert {outcome, current_poll(event_id).status, recorded()} ==
               {%{closed: 0, failed: [], stopped_by: nil}, :open, []}
    end
  end

  # Something else closes the poll between the run's read of it and its
  # close: one DatePollClosed is recorded for a poll, with what closed it
  # first, so the run stores nothing.
  for {label, competing, reason} <- [
        {"another run closed", :close, "deadline"},
        {"a set date closed", :set_date, "set_date"},
        {"a cancel closed", :cancel, "cancel"}
      ] do
    test "skips a poll #{label} between the run's read and its close" do
      %{event_id: event_id} = picking!()
      competing = unquote(competing)
      :ok = LateDatePollRepository.compete_before_close(fn -> move_on!(competing, event_id) end)

      outcome = run(LateDatePollRepository, @after_the_deadline)

      assert {outcome, Enum.map(recorded(), & &1["reason"])} ==
               {%{closed: 0, failed: [], stopped_by: nil}, [unquote(reason)]}
    end
  end

  # A backlog, such as the deadlines that passed while the server was down,
  # is read a batch at a time, the deadline that passed first, first. The
  # later one is opened first, so the order stored is not the deadlines'.
  test "closes every poll due, batch after batch, the deadline that passed first, first" do
    batch_size = 1
    later = picking!(@later_deadline_at_local)
    earlier = picking!(@deadline_at_local)
    expected_order = [earlier.poll_id, later.poll_id]

    outcome = run(EctoDatePollRepository, @after_both_deadlines, batch_size)

    assert {outcome.closed, Enum.map(recorded(), & &1["date_poll_id"])} == {2, expected_order}
  end

  # Each poll is closed in a transaction of its own. The one that fails
  # heads every batch read while it stays open: the run must still go past
  # it, to the others, and end.
  test "closes the other polls when closing one fails, and reports the event of the one that failed" do
    batch_size = 1
    failing = picking!(@deadline_at_local)
    other = picking!(@later_deadline_at_local)
    :ok = FailingDatePollRepository.fail_closing(failing.event_id)

    outcome = run(FailingDatePollRepository, @after_both_deadlines, batch_size)

    assert {outcome.closed, Enum.map(outcome.failed, & &1.event_id),
            current_poll(failing.event_id).status, current_poll(other.event_id).status} ==
             {1, [failing.event_id], :open, :closed}
  end

  # A stored poll the domain no longer takes, as a time zone dropped from
  # the time zone database would leave: written here with SQL. The run must
  # report it and read on past it, rather than stop at it every run.
  test "reports a stored poll the domain no longer takes as failed, and closes those after it" do
    batch_size = 1
    unreadable = picking!(@deadline_at_local)
    other = picking!(@later_deadline_at_local)
    unreadable_event_id = unreadable.event_id

    Repo.query!(
      "UPDATE event_planning.date_polls SET time_zone = 'Mars/Olympus_Mons' WHERE id = $1",
      [Ecto.UUID.dump!(unreadable.poll_id)]
    )

    outcome = run(EctoDatePollRepository, @after_both_deadlines, batch_size)

    assert %{
             closed: 1,
             failed: [%{event_id: ^unreadable_event_id, kind: :error, reason: %DomainError{}}],
             stopped_by: nil
           } = outcome

    assert {stored_status(unreadable.poll_id), stored_status(other.poll_id)} == {:open, :closed}
  end

  # The read and the domain agree on which polls are due, so only a
  # repository that reads past the run's instant, as this one does, hands
  # the run a poll whose deadline has not passed.
  test "reports a poll the domain refuses to close as failed, with the refusal's reason" do
    %{event_id: event_id} = picking!()
    :ok = FailingDatePollRepository.read_at(@after_the_deadline)
    expected_failed = [%{event_id: event_id, kind: :refused, reason: :deadline_not_passed}]

    outcome = run(FailingDatePollRepository, @deadline)

    assert {outcome, current_poll(event_id).status} ==
             {%{closed: 0, failed: expected_failed, stopped_by: nil}, :open}
  end

  defp run(polls, now, batch_size \\ @batch_size),
    do:
      CloseDatePollsAtDeadline.run(
        EctoEventRepository,
        polls,
        EctoParticipationRepository,
        now,
        batch_size
      )

  defp move_on!(:close, _event_id),
    do: %{closed: 1} = run(EctoDatePollRepository, @after_the_deadline)

  defp move_on!(:cancel, event_id),
    do: {:ok, _cancelled} = EventPlanning.cancel_event(acting(event_id, @organizer_id))

  defp move_on!(:set_date, event_id) do
    schedule = %{
      starts_at_local: "2027-06-20T18:00",
      time_zone: "Europe/Paris",
      duration_minutes: 180
    }

    {:ok, _scheduled} =
      event_id
      |> acting(@organizer_id)
      |> Map.put(:schedule, schedule)
      |> then(&SetDate.run(EctoEventRepository, EctoDatePollRepository, &1, @now))
  end

  # The event as an older server stores it, past the repositories.
  defp move_on_leaving_the_poll_open!(event_id, status) do
    {1, nil} =
      Repo.update_all(
        from(event in EventRecord, where: event.id == ^event_id),
        set: [
          status: status,
          starts_at: ~U[2027-06-20 16:00:00Z],
          time_zone: "Europe/Paris",
          duration_minutes: 180
        ]
      )
  end

  defp acting(event_id, person_id), do: %{event_id: event_id, acting_person_id: person_id}

  defp interested!(event_id, person_id),
    do: {:ok, _participation} = EventPlanning.declare_interest(acting(event_id, person_id))

  defp vote(event_id, person_id, answers) do
    event_id
    |> acting(person_id)
    |> Map.put(
      :answers,
      for({option_id, answer} <- answers, do: %{option_id: option_id, answer: answer})
    )
    |> EventPlanning.vote_on_date_poll()
  end

  defp current_poll(event_id) do
    {:ok, poll} = EctoDatePollRepository.current(EventId.new!(event_id))
    poll
  end

  # The status as stored, for a poll the repository can no longer read.
  defp stored_status(poll_id),
    do: Repo.one!(from poll in DatePollRecord, where: poll.id == ^poll_id, select: poll.status)

  defp event_status(event_id) do
    {:ok, event} = EctoEventRepository.fetch(EventId.new!(event_id))
    event.status
  end

  defp recorded do
    Repo.all(
      from row in OutboxRow,
        where: row.type == "DatePollClosed",
        order_by: [row.transaction_id, row.sequence],
        select: row.payload
    )
  end

  defp votes_recorded,
    do:
      Repo.aggregate(
        from(row in OutboxRow,
          where: row.type in ["AvailabilitySubmitted", "AvailabilityChanged"]
        ),
        :count
      )

  # A published call for interest with a poll open on it until the
  # deadline: its ID, the poll's and its date options'.
  defp picking!(deadline_at_local \\ @deadline_at_local) do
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
      deadline_at_local: deadline_at_local,
      bump_every_day: false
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
