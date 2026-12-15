defmodule Server.EventPlanning.Application.PickDateTest do
  use Server.DataCase, async: true

  import Ecto.Query
  import Server.EventVersionsFixture
  import Server.SnowflakeFixture

  alias Server.DomainEvents.OutboxRow
  alias Server.EventPlanning
  alias Server.EventPlanning.Application.CloseDatePollsAtDeadline
  alias Server.EventPlanning.Application.DraftEvent
  alias Server.EventPlanning.Application.OpenDatePoll
  alias Server.EventPlanning.Application.PickDate
  alias Server.EventPlanning.Application.PublishEvent
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.ForumChannelsStubs
  alias Server.EventPlanning.Infrastructure.DatePollRecord
  alias Server.EventPlanning.Infrastructure.EctoDatePollRepository
  alias Server.EventPlanning.Infrastructure.EctoEventRepository
  alias Server.EventPlanning.Infrastructure.EctoParticipationRepository
  alias Server.EventPlanning.LateEventRepository
  alias Server.EventPlanning.OlderServer

  @now ~U[2026-12-06 12:00:00Z]
  @organizer_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"
  @voter_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d"
  @other_voter_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5e"
  @unknown_option_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a61"
  @after_the_deadline ~U[2999-06-09 16:00:01Z]
  @batch_size 100
  # 18:00 in Paris on June 13, 2999, is 16:00 UTC (summer time).
  @saturday_start "2999-06-12T18:00"
  @sunday_start "2999-06-13T18:00"
  @sunday_starts_at ~U[2999-06-13 16:00:00Z]

  # The poll's close, the choice and the new date commit together, in that
  # order. The bot asks everyone Interested to confirm only for the
  # EventScheduled whose Event version numbers the event's schedule.
  test "picks a date option of an open poll, closing it, and records DatePollClosed, DateChosen, then EventScheduled" do
    %{event_id: event_id, poll_id: poll_id, options: [_saturday, sunday]} = picking!()
    {version_before, _recorded} = versions(event_id)
    scheduled_version = version_before + 3

    expected_recorded = [
      {"DatePollClosed", version_before + 1,
       %{"event_id" => event_id, "date_poll_id" => poll_id, "reason" => "pick"}},
      {"DateChosen", version_before + 2, date_chosen(event_id, poll_id, sunday)},
      {"EventScheduled", scheduled_version, event_scheduled(event_id)}
    ]

    {:ok, scheduled} = pick(event_id, sunday)

    assert {scheduled.status, scheduled.schedule.starts_at, scheduled.date_set,
            scheduled.schedule_event_version, poll_state(event_id),
            recorded_after(event_id, version_before)} ==
             {:scheduled, @sunday_starts_at, true, scheduled_version, {:closed, :pick, sunday},
              expected_recorded}
  end

  # It stays why it closed: a poll closes once.
  test "picks a date option of a poll its deadline closed, recording DateChosen then EventScheduled alone" do
    %{event_id: event_id, poll_id: poll_id, options: [_saturday, sunday]} = picking!()
    close_at_deadline!()
    {version_before, _recorded} = versions(event_id)
    scheduled_version = version_before + 2

    expected_recorded = [
      {"DateChosen", version_before + 1, date_chosen(event_id, poll_id, sunday)},
      {"EventScheduled", scheduled_version, event_scheduled(event_id)}
    ]

    {:ok, scheduled} = pick(event_id, sunday)

    assert {scheduled.status, scheduled.schedule_event_version, poll_state(event_id),
            recorded_after(event_id, version_before)} ==
             {:scheduled, scheduled_version, {:closed, :deadline, sunday}, expected_recorded}
  end

  # The tally is the one the poll closed with: a voter off the roster then
  # does not count.
  test "freezes which ballots the tally counts to those of the roster as the pick closes the poll" do
    %{event_id: event_id, options: [saturday, sunday]} = picking!()

    for voter <- [@voter_id, @other_voter_id] do
      {:ok, _interested} = EventPlanning.declare_interest(acting(event_id, voter))
      answers = for option <- [saturday, sunday], do: %{option_id: option, answer: :yes}

      {:ok, _view} =
        EventPlanning.vote_on_date_poll(Map.put(acting(event_id, voter), :answers, answers))
    end

    {:ok, _declined} = EventPlanning.decline_participation(acting(event_id, @other_voter_id))

    {:ok, _scheduled} = pick(event_id, sunday)

    {:ok, view} = EventPlanning.get_date_poll(acting(event_id, nil))
    assert Enum.map(view.counted, & &1.value) == [@voter_id]
  end

  # An opening takes its poll's ID before the event's lock: while it waits,
  # another one opens a poll with a later ID, which closes, then the first
  # one commits. The current poll is closed and another one open: no poll
  # stays open on a scheduled event, and the pick ends.
  @tag timeout: 5_000
  test "closes the open poll of an event whose current poll, the one picked from, is closed" do
    event_id = gauging_interest!()
    behind = open!(event_id)
    close_at_deadline!()
    replace!(event_id, :closed)
    OlderServer.leave_open!(behind)
    {:ok, current} = EctoDatePollRepository.current(EventId.new!(event_id))
    sunday = List.last(current.options).id.value

    {:ok, scheduled} = pick(event_id, sunday)

    assert {scheduled.status, poll_state(event_id), stored_state(behind)} ==
             {:scheduled, {:closed, :deadline, sunday}, {:closed, :pick, nil}}
  end

  # A draft is private to its organizers: telling it apart from a missing
  # event would reveal it.
  for {label, arrange} <- [
        {"a draft the Person does not organize", :draft},
        {"an ID no event has", "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a60"},
        {"an ID that is no EventId", "the picnic"}
      ] do
    test "finds no event to pick the date of under #{label}" do
      event_id = event_id(unquote(arrange))

      assert pick(event_id, @unknown_option_id, person_id: @voter_id) == {:error, :not_found}
    end
  end

  test "records nothing for a date option whose start has passed, leaving its poll open" do
    %{event_id: event_id, options: [saturday, _sunday]} = picking!()
    {version_before, _recorded} = versions(event_id)
    after_saturday_started = ~U[2999-06-12 16:00:01Z]

    result = pick(event_id, saturday, now: after_saturday_started)

    assert {result, poll_state(event_id), recorded_after(event_id, version_before)} ==
             {{:error, :option_passed}, {:open, nil, nil}, []}
  end

  # Between the pick's read and its write: what it was decided on no longer
  # holds, so it is decided again from what is stored.
  describe "a pick another write overtakes" do
    test "is refused as scheduled already when another pick committed first, recording one EventScheduled" do
      %{event_id: event_id, options: [saturday, sunday]} = picking!()
      {version_before, _recorded} = versions(event_id)
      LateEventRepository.compete_before_pick_date(fn -> {:ok, _} = pick(event_id, saturday) end)

      result = pick(event_id, sunday, events: LateEventRepository)

      assert {result, poll_state(event_id), types_after(event_id, version_before)} ==
               {{:error, :already_scheduled}, {:closed, :pick, saturday},
                ["DatePollClosed", "DateChosen", "EventScheduled"]}
    end

    # Each closes the poll and ends the choice: the event has its date, or
    # takes none any more, so the pick records nothing.
    for {label, write, refusal, closed_reason, recorded} <- [
          {"as scheduled already when a set date", :set_date, :already_scheduled, :set_date,
           ["DatePollClosed", "EventScheduled"]},
          {"as cancelled already when a cancel", :cancel, :already_cancelled, :cancel,
           ["DatePollClosed", "EventCancelled"]}
        ] do
      test "is refused #{label} committed first, recording nothing of its own" do
        %{event_id: event_id, options: [_saturday, sunday]} = picking!()
        {version_before, _recorded} = versions(event_id)

        LateEventRepository.compete_before_pick_date(fn -> move_on!(unquote(write), event_id) end)

        result = pick(event_id, sunday, events: LateEventRepository)

        assert {result, poll_state(event_id), types_after(event_id, version_before)} ==
                 {{:error, unquote(refusal)}, {:closed, unquote(closed_reason), nil},
                  unquote(recorded)}
      end
    end

    test "goes through when the deadline closed the poll first, recording one DatePollClosed" do
      %{event_id: event_id, options: [_saturday, sunday]} = picking!()
      {version_before, _recorded} = versions(event_id)
      LateEventRepository.compete_before_pick_date(&close_at_deadline!/0)

      {:ok, scheduled} = pick(event_id, sunday, events: LateEventRepository)

      assert {scheduled.status, poll_state(event_id), types_after(event_id, version_before)} ==
               {:scheduled, {:closed, :deadline, sunday},
                ["DatePollClosed", "DateChosen", "EventScheduled"]}
    end

    # The option is the replaced poll's, whose ballots count for nothing:
    # with the new poll closed too, no open poll tells that it was replaced.
    for {label, status} <- [{"open", :open}, {"closed already too", :closed}] do
      test "is refused, naming the date option, when a new poll, #{label}, replaced the closed one" do
        %{event_id: event_id, options: [_saturday, sunday]} = picking!()
        close_at_deadline!()
        {version_before, _recorded} = versions(event_id)

        LateEventRepository.compete_before_pick_date(fn ->
          replace!(event_id, unquote(status))
        end)

        result = pick(event_id, sunday, events: LateEventRepository)

        assert {result, "EventScheduled" in types_after(event_id, version_before)} ==
                 {{:error,
                   {:invalid, [:option_id], "the date option is not one of the current poll's"}},
                  false}
      end
    end
  end

  defp event_id(:draft), do: draft!()
  defp event_id(event_id), do: event_id

  # The other commands that fix the event's date or end it: a set date, with
  # a date that is no option of its poll, and a cancel.
  defp move_on!(:set_date, event_id) do
    schedule = %{
      starts_at_local: "2999-06-20T18:00",
      time_zone: "Europe/Paris",
      duration_minutes: 180
    }

    {:ok, _scheduled} =
      event_id
      |> acting(@organizer_id)
      |> Map.put(:schedule, schedule)
      |> EventPlanning.set_date()
  end

  defp move_on!(:cancel, event_id),
    do: {:ok, _cancelled} = EventPlanning.cancel_event(acting(event_id, @organizer_id))

  # A new poll on the event, left open or closed by its deadline.
  defp replace!(event_id, :open), do: open!(event_id)

  defp replace!(event_id, :closed) do
    open!(event_id)
    close_at_deadline!()
  end

  defp types_after(event_id, version),
    do: for({type, _version, _payload} <- recorded_after(event_id, version), do: type)

  defp date_chosen(event_id, poll_id, option_id),
    do: %{
      "event_id" => event_id,
      "date_poll_id" => poll_id,
      "option_id" => option_id,
      "person_id" => @organizer_id
    }

  # With Sunday's start and the poll's duration and time zone.
  defp event_scheduled(event_id),
    do: %{
      "event_id" => event_id,
      "person_id" => @organizer_id,
      "schedule" => %{
        "starts_at" => "2999-06-13T16:00:00Z",
        "time_zone" => "Europe/Paris",
        "duration_minutes" => 180
      }
    }

  defp pick(event_id, option_id, options \\ []) do
    PickDate.run(
      Keyword.get(options, :events, EctoEventRepository),
      EctoDatePollRepository,
      event_id
      |> acting(Keyword.get(options, :person_id, @organizer_id))
      |> Map.put(:option_id, option_id),
      Keyword.get(options, :now, @now)
    )
  end

  defp close_at_deadline! do
    %{closed: 1} =
      CloseDatePollsAtDeadline.run(
        EctoEventRepository,
        EctoDatePollRepository,
        EctoParticipationRepository,
        @after_the_deadline,
        @batch_size
      )
  end

  defp acting(event_id, person_id), do: %{event_id: event_id, acting_person_id: person_id}

  defp poll_state(event_id) do
    {:ok, poll} = EctoDatePollRepository.current(EventId.new!(event_id))
    {poll.status, poll.closed_reason, poll.chosen_option_id && poll.chosen_option_id.value}
  end

  # The poll as stored, whichever poll of its event is the current one.
  defp stored_state(poll) do
    Repo.one!(
      from record in DatePollRecord,
        where: record.id == ^poll.id.value,
        select: {record.status, record.closed_reason, record.chosen_option_id}
    )
  end

  # The domain events recorded about the event past `version`, in outbox
  # order, each with its Event version.
  defp recorded_after(event_id, version) do
    Repo.all(
      from row in OutboxRow,
        where:
          fragment("?->>'event_id'", row.payload) == ^event_id and row.event_version > ^version,
        order_by: [row.transaction_id, row.sequence],
        select: {row.type, row.event_version, row.payload}
    )
  end

  # A published call for interest with a poll open on it: its ID, the
  # poll's and its date options', Saturday then Sunday.
  defp picking! do
    event_id = gauging_interest!()
    poll = open!(event_id)
    %{event_id: event_id, poll_id: poll.id.value, options: Enum.map(poll.options, & &1.id.value)}
  end

  defp gauging_interest! do
    event_id = draft!()

    {:ok, _published} =
      PublishEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        acting(event_id, @organizer_id),
        @now
      )

    event_id
  end

  defp draft! do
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

    draft.id.value
  end

  defp open!(event_id) do
    stated_poll = %{
      options: [%{starts_at_local: @saturday_start}, %{starts_at_local: @sunday_start}],
      duration_minutes: 180,
      time_zone: "Europe/Paris",
      deadline_at_local: "2999-06-09T18:00",
      bump_every_day: false
    }

    {:ok, poll} =
      OpenDatePoll.run(
        EctoEventRepository,
        EctoDatePollRepository,
        Map.put(acting(event_id, @organizer_id), :poll, stated_poll),
        @now
      )

    poll
  end
end
