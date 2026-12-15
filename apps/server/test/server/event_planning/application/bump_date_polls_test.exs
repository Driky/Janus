defmodule Server.EventPlanning.Application.BumpDatePollsTest do
  use Server.DataCase, async: true
  use ExUnitProperties

  import Ecto.Query
  import Server.EventPlanning.BumpScheduleGenerators
  import Server.EventVersionsFixture
  import Server.SnowflakeFixture

  alias Server.DomainEvents.OutboxRow
  alias Server.EventPlanning
  alias Server.EventPlanning.Application.BumpDatePolls
  alias Server.EventPlanning.Application.CloseDatePollsAtDeadline
  alias Server.EventPlanning.Application.DraftEvent
  alias Server.EventPlanning.Application.OpenDatePoll
  alias Server.EventPlanning.Application.PublishEvent
  alias Server.EventPlanning.Domain.DatePoll
  alias Server.EventPlanning.Domain.DomainError
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.FailingDatePollRepository
  alias Server.EventPlanning.ForumChannelsStubs
  alias Server.EventPlanning.Infrastructure.EctoDatePollRepository
  alias Server.EventPlanning.Infrastructure.EctoEventRepository
  alias Server.EventPlanning.Infrastructure.EctoParticipationRepository
  alias Server.EventPlanning.LateDatePollRepository

  @organizer_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"
  @batch_size 100
  # The poll is open from ten days and an hour before its deadline, 18:00
  # in Paris, in summer.
  @opened_at ~U[2027-05-30 15:00:00Z]
  @deadline_at_local "2027-06-09T18:00"
  @two_days_before ~U[2027-06-07 16:00:00Z]
  # A poll half an hour later, whose bump instant is in the other's hour.
  @later_deadline_at_local "2027-06-09T18:30"
  @two_days_before_the_later ~U[2027-06-07 16:30:00Z]
  @nothing_bumped %{bumped: 0, failed: [], stopped_by: nil}

  # The bump and its domain event commit together.
  test "bumps an open poll at its bump instant, recording DatePollBumpDue with the event's next version" do
    %{event_id: event_id, poll_id: poll_id} = picking!()
    {version_before, _recorded} = versions(event_id)
    expected_version = version_before + 1

    outcome = run(EctoDatePollRepository, @two_days_before)

    poll = current_poll(event_id)
    {version, recorded_versions} = versions(event_id)

    assert {outcome, {poll.status, poll.last_bump_at}, recorded(),
            {version, List.last(recorded_versions)}} ==
             {%{bumped: 1, failed: [], stopped_by: nil}, {:open, @two_days_before},
              [%{"event_id" => event_id, "date_poll_id" => poll_id}],
              {expected_version, expected_version}}
  end

  # The job runs every minute: here every hour from the opening to past the
  # deadline, which meets every bump instant and the end of its hour of
  # grace.
  for {label, bump_every_day, opened_at, expected} <- [
        {"on the last 3 days", false, @opened_at, 3},
        {"on every day from 24 hours after it opened, with Bump every day,", true, @opened_at, 9},
        {"never when it opened less than 24 hours before its deadline", true,
         ~U[2027-06-08 16:00:01Z], 0},
        {"once when it opened 48 hours before its deadline", false, ~U[2027-06-07 16:00:00Z], 1}
      ] do
    test "bumps a poll #{label}, once an instant, however often it runs" do
      opened_at = unquote(Macro.escape(opened_at))
      _picking = picking!(bump_every_day: unquote(bump_every_day), now: opened_at)
      hours = 0..(11 * 24)

      outcomes =
        for hour <- hours,
            now = DateTime.add(opened_at, hour, :hour),
            do: run(EctoDatePollRepository, now)

      assert {Enum.sum_by(outcomes, & &1.bumped), Enum.flat_map(outcomes, & &1.failed),
              length(recorded())} == {unquote(expected), [], unquote(expected)}
    end
  end

  # The server was down across the bump instant: back within the hour, it
  # bumps late, and later it skips that bump, the next one coming as usual.
  for {label, now, expected} <- [
        {"an hour after a bump instant", ~U[2027-06-07 17:00:00.000000Z], 1},
        {"more than an hour after it", ~U[2027-06-07 17:00:00.000001Z], 0},
        {"just before it", ~U[2027-06-07 15:59:59.999999Z], 0}
      ] do
    test "bumps #{expected} polls when it first runs #{label}" do
      _picking = picking!()

      outcome = run(EctoDatePollRepository, unquote(Macro.escape(now)))

      assert {outcome, length(recorded())} ==
               {%{@nothing_bumped | bumped: unquote(expected)}, unquote(expected)}
    end
  end

  # Both jobs run every minute, here every hour, past the deadline: the
  # deadline closes the poll and schedules the event at once, so no run
  # finds it closed on an event still picking a date.
  test "bumps a poll with auto-accept on until its deadline schedules the event with the clear leader, and never after" do
    %{event_id: event_id} = picking!(bump_every_day: true, auto_accept: true)
    lead!(event_id)
    hours = 0..(13 * 24)

    runs =
      for hour <- hours, now = DateTime.add(@opened_at, hour, :hour) do
        bumped = run(EctoDatePollRepository, now)
        closed = pass_deadline(now)
        {bumped.failed ++ closed.failed, bumped.bumped, closed.closed}
      end

    {:ok, event} = EctoEventRepository.fetch(EventId.new!(event_id))

    assert {Enum.flat_map(runs, &elem(&1, 0)), Enum.sum_by(runs, &elem(&1, 1)),
            Enum.sum_by(runs, &elem(&1, 2)), event.status, length(recorded())} ==
             {[], 9, 1, :scheduled, 9}
  end

  # What closed the poll ended the vote. The deadline closes it later than
  # any bump instant.
  for {label, command} <- [
        {"closed early", :close_date_poll},
        {"whose event was cancelled", :cancel_event},
        {"one of whose options was picked", :pick_date},
        {"whose event had its date set", :set_date}
      ] do
    test "leaves a poll #{label} alone, recording nothing" do
      %{event_id: event_id, poll_id: poll_id} = picking!()
      move_on!(unquote(command), event_id, poll_id)

      outcome = run(EctoDatePollRepository, @two_days_before)

      assert {outcome, recorded()} == {@nothing_bumped, []}
    end
  end

  # The first poll was bumped until its deadline closed it: the next one
  # counts from its own opening and deadline.
  test "bumps a second poll of an event at its own bump instants" do
    %{event_id: event_id, poll_id: first_poll_id} = picking!()
    %{bumped: 1} = run(EctoDatePollRepository, @two_days_before)
    after_the_deadline = ~U[2027-06-09 16:00:01Z]
    # 20:00 in Paris, and 24 hours before.
    second_deadline_at_local = "2027-06-11T20:00"
    a_day_before_the_second = ~U[2027-06-10 18:00:00Z]
    second_option_days = ["2027-06-19", "2027-06-20"]

    %{closed: 1} = pass_deadline(after_the_deadline)

    second_poll_id =
      open_poll!(event_id,
        now: after_the_deadline,
        deadline_at_local: second_deadline_at_local,
        option_days: second_option_days
      )

    outcome = run(EctoDatePollRepository, a_day_before_the_second)

    assert {outcome.bumped, Enum.map(recorded(), & &1["date_poll_id"])} ==
             {1, [first_poll_id, second_poll_id]}
  end

  # An organizer closes the poll early and opens another from the setup
  # card, with a later deadline: the new one was bumped for no instant, so
  # it gets its own, and the first one no more.
  test "bumps the poll opened after one closed early, whatever the closed one was bumped for" do
    %{event_id: event_id, poll_id: first_poll_id} = picking!()
    %{bumped: 1} = run(EctoDatePollRepository, @two_days_before)
    move_on!(:close_date_poll, event_id, first_poll_id)
    reopened_at = ~U[2027-06-08 15:00:00Z]
    second_deadline_at_local = "2027-06-10T18:00"
    # 24 hours before the second deadline.
    second_bump_instant = ~U[2027-06-09 16:00:00Z]
    # 24 hours before the first deadline, an hour after the second opened.
    first_bump_instant = ~U[2027-06-08 16:00:00Z]

    second_poll_id =
      open_poll!(event_id, now: reopened_at, deadline_at_local: second_deadline_at_local)

    at_the_first_ones_instant = run(EctoDatePollRepository, first_bump_instant)
    at_its_own = run(EctoDatePollRepository, second_bump_instant)

    assert {at_the_first_ones_instant.bumped, at_its_own.bumped,
            Enum.map(recorded(), & &1["date_poll_id"])} ==
             {0, 1, [first_poll_id, second_poll_id]}
  end

  # Something else commits between the run's read of the poll and its bump:
  # another run bumps it for that instant, or the vote ends.
  for {label, competing, expected} <- [
        {"another run bumped", :bump, 1},
        {"an organizer closed", :close_date_poll, 0},
        {"a cancel closed", :cancel_event, 0},
        {"a pick closed", :pick_date, 0},
        {"a set date closed", :set_date, 0},
        {"the deadline job closed, choosing its clear leader,", :auto_accept, 0}
      ] do
    test "skips a poll #{label} between the run's read and its bump" do
      %{event_id: event_id, poll_id: poll_id} = picking!(auto_accept: true)
      lead!(event_id)
      competing = unquote(competing)

      :ok =
        LateDatePollRepository.compete_before_bump(fn ->
          move_on!(competing, event_id, poll_id)
        end)

      outcome = run(LateDatePollRepository, @two_days_before)

      assert {outcome, length(recorded())} == {@nothing_bumped, unquote(expected)}
    end
  end

  test "bumps every poll due, batch after batch, the earliest deadline first" do
    batch_size = 1
    later = picking!(deadline_at_local: @later_deadline_at_local)
    earlier = picking!()

    outcome = run(EctoDatePollRepository, @two_days_before_the_later, batch_size)

    assert {outcome.bumped, Enum.map(recorded(), & &1["date_poll_id"])} ==
             {2, [earlier.poll_id, later.poll_id]}
  end

  # The one that fails heads every batch read while no bump of it is
  # stored: the run must still go past it, to the others, and end, and the
  # next run, within the hour, bump it.
  test "bumps the other polls when bumping one fails, and that one at the next run" do
    batch_size = 1
    failing = picking!()
    _other = picking!()
    :ok = FailingDatePollRepository.fail_bumping(failing.event_id)

    outcome = run(FailingDatePollRepository, @two_days_before, batch_size)
    next_outcome = run(EctoDatePollRepository, DateTime.add(@two_days_before, 1, :minute))

    assert {outcome.bumped, Enum.map(outcome.failed, & &1.event_id), next_outcome.bumped} ==
             {1, [failing.event_id], 1}
  end

  # A stored poll the domain no longer takes, as a time zone dropped from
  # the time zone database would leave: written here with SQL.
  test "reports a stored poll the domain no longer takes as failed, and bumps those after it" do
    batch_size = 1
    unreadable = picking!()
    _other = picking!(deadline_at_local: @later_deadline_at_local)
    unreadable_event_id = unreadable.event_id

    Repo.query!(
      "UPDATE event_planning.date_polls SET time_zone = 'Mars/Olympus_Mons' WHERE id = $1",
      [Ecto.UUID.dump!(unreadable.poll_id)]
    )

    assert %{
             bumped: 1,
             failed: [%{event_id: ^unreadable_event_id, kind: :error, reason: %DomainError{}}],
             stopped_by: nil
           } = run(EctoDatePollRepository, @two_days_before_the_later, batch_size)
  end

  # The read and the domain agree on which polls a bump is due for, so only
  # a repository that reads past the run's instant, as this one does, hands
  # the run a poll with none due.
  test "reports a poll the domain refuses to bump as failed, with the refusal's reason" do
    %{event_id: event_id} = picking!()
    just_before = ~U[2027-06-07 15:59:59Z]
    :ok = FailingDatePollRepository.read_at(@two_days_before)
    expected_failed = [%{event_id: event_id, kind: :refused, reason: :no_bump_due}]

    outcome = run(FailingDatePollRepository, just_before)

    assert {outcome, recorded()} == {%{@nothing_bumped | failed: expected_failed}, []}
  end

  # The read states the domain's rule in SQL, so that a run reads only the
  # polls it bumps: the two must not drift apart.
  property "reads a poll as due exactly when the domain bumps it" do
    %{event_id: event_id, poll_id: poll_id} = picking!()

    check all schedule <- bump_schedule(),
              last_bumped_days_before <- one_of([constant(nil), integer(1..12)]),
              now <- run_instant(schedule),
              max_runs: 400 do
      :ok = store_schedule!(poll_id, schedule, last_bumped_days_before)
      poll = current_poll(event_id)

      {read, _cursor} = EctoDatePollRepository.due_to_bump(now, nil, @batch_size)

      assert read == bumped_by_the_domain(poll, now)
    end
  end

  # What the read should answer: the poll, when the domain bumps it.
  defp bumped_by_the_domain(poll, now) do
    case DatePoll.bump(poll, now) do
      {:ok, _bumped, _recorded} -> [{:ok, poll}]
      {:error, :no_bump_due} -> []
    end
  end

  # Written with SQL: no use case moves a poll's opening or deadline.
  defp store_schedule!(poll_id, schedule, last_bumped_days_before) do
    last_bump_at =
      last_bumped_days_before &&
        DateTime.add(schedule.deadline_at, -last_bumped_days_before, :day)

    {1, nil} =
      Repo.update_all(
        from(poll in "date_polls",
          prefix: "event_planning",
          where: poll.id == type(^poll_id, :binary_id)
        ),
        set: [
          opened_at: schedule.opened_at,
          deadline_at: schedule.deadline_at,
          bump_every_day: schedule.bump_every_day,
          auto_accept: schedule.auto_accept,
          last_bump_at: last_bump_at
        ]
      )

    :ok
  end

  defp run(polls, now, batch_size \\ @batch_size), do: BumpDatePolls.run(polls, now, batch_size)

  defp pass_deadline(now) do
    CloseDatePollsAtDeadline.run(
      EctoEventRepository,
      EctoDatePollRepository,
      EctoParticipationRepository,
      now,
      @batch_size
    )
  end

  defp move_on!(:auto_accept, _event_id, _poll_id),
    do: %{closed: 1} = pass_deadline(~U[2027-06-09 16:00:01Z])

  defp move_on!(:bump, _event_id, _poll_id),
    do: %{bumped: 1} = run(EctoDatePollRepository, @two_days_before)

  defp move_on!(:close_date_poll, event_id, poll_id) do
    {:ok, _closed} =
      event_id |> acting() |> Map.put(:date_poll_id, poll_id) |> EventPlanning.close_date_poll()
  end

  defp move_on!(:cancel_event, event_id, _poll_id),
    do: {:ok, _cancelled} = event_id |> acting() |> EventPlanning.cancel_event()

  defp move_on!(:pick_date, event_id, _poll_id) do
    [option | _others] = current_poll(event_id).options

    {:ok, _scheduled} =
      event_id |> acting() |> Map.put(:option_id, option.id.value) |> EventPlanning.pick_date()
  end

  defp move_on!(:set_date, event_id, _poll_id) do
    schedule = %{
      starts_at_local: "2027-06-19T18:00",
      duration_minutes: 180,
      time_zone: "Europe/Paris"
    }

    {:ok, _scheduled} =
      event_id |> acting() |> Map.put(:schedule, schedule) |> EventPlanning.set_date()
  end

  # The organizer, on the roster, is available on the first date option
  # only, which leads.
  defp lead!(event_id) do
    {:ok, _participation} = event_id |> acting() |> EventPlanning.declare_interest()
    [first | others] = current_poll(event_id).options

    answers = [
      %{option_id: first.id.value, answer: :yes}
      | Enum.map(others, &%{option_id: &1.id.value, answer: :no})
    ]

    {:ok, _view} =
      event_id |> acting() |> Map.put(:answers, answers) |> EventPlanning.vote_on_date_poll()
  end

  defp acting(event_id), do: %{event_id: event_id, acting_person_id: @organizer_id}

  defp current_poll(event_id) do
    {:ok, poll} = EctoDatePollRepository.current(EventId.new!(event_id))
    poll
  end

  defp recorded do
    Repo.all(
      from row in OutboxRow,
        where: row.type == "DatePollBumpDue",
        order_by: [row.transaction_id, row.sequence],
        select: row.payload
    )
  end

  # A published call for interest with a poll open on it until the
  # deadline: its ID and the poll's.
  defp picking!(options \\ []) do
    now = Keyword.get(options, :now, @opened_at)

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
        now
      )

    event_id = draft.id.value

    {:ok, _published} =
      PublishEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        acting(event_id),
        now
      )

    %{event_id: event_id, poll_id: open_poll!(event_id, options)}
  end

  defp open_poll!(event_id, options) do
    option_days = Keyword.get(options, :option_days, ["2027-06-12", "2027-06-13"])

    stated_poll = %{
      options: Enum.map(option_days, &%{starts_at_local: &1 <> "T18:00"}),
      duration_minutes: 180,
      time_zone: "Europe/Paris",
      deadline_at_local: Keyword.get(options, :deadline_at_local, @deadline_at_local),
      bump_every_day: Keyword.get(options, :bump_every_day, false),
      auto_accept: Keyword.get(options, :auto_accept, false)
    }

    {:ok, poll} =
      OpenDatePoll.run(
        EctoEventRepository,
        EctoDatePollRepository,
        event_id |> acting() |> Map.put(:poll, stated_poll),
        Keyword.get(options, :now, @opened_at)
      )

    poll.id.value
  end
end
