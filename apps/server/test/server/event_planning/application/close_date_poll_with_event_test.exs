defmodule Server.EventPlanning.Application.CloseDatePollWithEventTest do
  # What a set date and a cancel do to the event's date poll.
  use Server.DataCase, async: true

  import Ecto.Query
  import Server.EventVersionsFixture
  import Server.SnowflakeFixture

  alias Server.DomainEvents.OutboxRow
  alias Server.EventPlanning
  alias Server.EventPlanning.Application.CancelEvent
  alias Server.EventPlanning.Application.CloseDatePollsAtDeadline
  alias Server.EventPlanning.Application.DraftEvent
  alias Server.EventPlanning.Application.OpenDatePoll
  alias Server.EventPlanning.Application.PublishEvent
  alias Server.EventPlanning.Application.SetDate
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.ForumChannelsStubs
  alias Server.EventPlanning.Infrastructure.DatePollRecord
  alias Server.EventPlanning.Infrastructure.EctoDatePollRepository
  alias Server.EventPlanning.Infrastructure.EctoEventRepository
  alias Server.EventPlanning.Infrastructure.EventRecord
  alias Server.EventPlanning.LateDatePollRepository
  alias Server.EventPlanning.LateEventRepository

  @now ~U[2026-12-06 12:00:00Z]
  @organizer_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"
  @voter_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d"
  @other_voter_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5e"
  @after_the_deadline ~U[2999-06-09 16:00:01Z]
  @batch_size 100
  @an_option_start "2999-06-12T18:00"
  @no_option_start "2999-06-20T18:00"

  # The date set is the organizers', an option's or not: no option is
  # chosen either way. The poll's close comes first, and the bot asks
  # everyone Interested to confirm only for the EventScheduled whose Event
  # version numbers the event's schedule.
  for {label, start, starts_at} <- [
        {"a date option's", @an_option_start, "2999-06-12T16:00:00Z"},
        {"no date option's", @no_option_start, "2999-06-20T16:00:00Z"}
      ] do
    test "closes the open poll of an event whose date is set, the date being #{label}, recording DatePollClosed then EventScheduled" do
      %{event_id: event_id, poll_id: poll_id} = picking!()
      {version_before, _recorded} = versions(event_id)
      closed_version = version_before + 1
      scheduled_version = version_before + 2

      expected_recorded = [
        {"DatePollClosed", closed_version,
         %{"event_id" => event_id, "date_poll_id" => poll_id, "reason" => "set_date"}},
        {"EventScheduled", scheduled_version,
         %{
           "event_id" => event_id,
           "person_id" => @organizer_id,
           "schedule" => %{
             "starts_at" => unquote(starts_at),
             "time_zone" => "Europe/Paris",
             "duration_minutes" => 180
           }
         }}
      ]

      {:ok, scheduled} = set_date(event_id, unquote(start), EctoEventRepository)

      assert {scheduled.status, scheduled.schedule_event_version, poll_state(event_id),
              recorded_after(event_id, version_before)} ==
               {:scheduled, scheduled_version, {:closed, :set_date, nil}, expected_recorded}
    end
  end

  # The bot draws the post closed for the EventCancelled, the last of the
  # two.
  test "closes the open poll of an event that is cancelled, recording DatePollClosed then EventCancelled" do
    %{event_id: event_id, poll_id: poll_id} = picking!()
    {version_before, _recorded} = versions(event_id)

    expected_recorded = [
      {"DatePollClosed", version_before + 1,
       %{"event_id" => event_id, "date_poll_id" => poll_id, "reason" => "cancel"}},
      {"EventCancelled", version_before + 2,
       %{"event_id" => event_id, "person_id" => @organizer_id}}
    ]

    {:ok, cancelled} = run(:cancel, event_id)

    assert {cancelled.status, poll_state(event_id), recorded_after(event_id, version_before)} ==
             {:cancelled, {:closed, :cancel, nil}, expected_recorded}
  end

  # Closed by its deadline with no date chosen, the poll stays why it
  # closed: it closes once.
  for {command, recorded_type} <- [set_date: "EventScheduled", cancel: "EventCancelled"] do
    test "leaves a closed poll as it is on a #{command}, recording #{recorded_type} alone" do
      %{event_id: event_id} = picking!()
      close_at_deadline!()
      {version_before, _recorded} = versions(event_id)

      {:ok, _event} = run(unquote(command), event_id)

      assert {poll_state(event_id), types_after(event_id, version_before)} ==
               {{:closed, :deadline, nil}, [unquote(recorded_type)]}
    end
  end

  # An opening commits between the command's read of the event, gauging
  # interest with no poll, and its write: the poll it never read is open on
  # the stored event all the same.
  for command <- [:set_date, :cancel] do
    test "closes a poll opened between a #{command}'s read and its write" do
      event_id = gauging_interest!()
      compete_before(unquote(command), fn -> open!(event_id) end)

      {:ok, _event} = run(unquote(command), event_id, LateEventRepository)

      assert poll_state(event_id) == {:closed, unquote(command), nil}
    end
  end

  # An opening takes its poll's ID before the event's lock: while it waits,
  # another one opens a poll with a later ID, which closes, then the first
  # one commits. The open poll is then not the one with the last ID, and
  # the command must close it all the same, rather than be decided again
  # for ever.
  for command <- [:set_date, :cancel] do
    @tag timeout: 5_000
    test "closes on a #{command} the open poll of an event whose last poll by ID is closed" do
      event_id = gauging_interest!()

      LateDatePollRepository.compete_before_open(fn ->
        open!(event_id)
        close_at_deadline!()
      end)

      stalled = open!(event_id, LateDatePollRepository)

      {:ok, _event} = run(unquote(command), event_id)

      assert stored_state(stalled) == {:closed, unquote(command)}
    end
  end

  # A server older than the close by a set date, serving during a rolling
  # deploy, schedules the event and leaves its poll open.
  test "closes the poll an older server left open on a scheduled event once that event is cancelled" do
    %{event_id: event_id} = picking!()

    {1, nil} =
      Repo.update_all(from(event in EventRecord, where: event.id == ^event_id),
        set: [
          status: :scheduled,
          starts_at: ~U[2999-06-20 16:00:00Z],
          time_zone: "Europe/Paris",
          duration_minutes: 180
        ]
      )

    {:ok, _cancelled} = run(:cancel, event_id)

    assert poll_state(event_id) == {:closed, :cancel, nil}
  end

  # The deadline closes the poll between the command's read of it, open, and
  # its write: the command still goes through, and closes nothing.
  for {command, recorded_type} <- [set_date: "EventScheduled", cancel: "EventCancelled"] do
    test "records one DatePollClosed when the deadline closes the poll between a #{command}'s read and its write" do
      %{event_id: event_id} = picking!()
      {version_before, _recorded} = versions(event_id)
      compete_before(unquote(command), &close_at_deadline!/0)

      {:ok, _event} = run(unquote(command), event_id, LateEventRepository)

      assert {poll_state(event_id), types_after(event_id, version_before)} ==
               {{:closed, :deadline, nil}, ["DatePollClosed", unquote(recorded_type)]}
    end
  end

  # A scheduled event still says why: its poll is closed. A cancelled one
  # takes no vote at all, whatever its poll says.
  for {command, refusal} <- [set_date: :poll_closed, cancel: :no_longer_open] do
    test "refuses a vote in a poll a #{command} closed as #{refusal}" do
      %{event_id: event_id, options: options} = picking!()
      interested!(event_id, @voter_id)
      {:ok, _event} = run(unquote(command), event_id)

      assert vote(event_id, @voter_id, Enum.map(options, &{&1, :yes})) ==
               {:error, unquote(refusal)}
    end
  end

  # The tally is the one the poll closed with: a voter who leaves the
  # roster afterwards still counts, and one off it then does not.
  test "freezes which ballots the tally counts to those of the roster as a set date closes the poll" do
    %{event_id: event_id, options: options} = picking!()
    answers = Enum.map(options, &{&1, :yes})

    interested!(event_id, @voter_id)
    interested!(event_id, @other_voter_id)
    {:ok, _view} = vote(event_id, @voter_id, answers)
    {:ok, _view} = vote(event_id, @other_voter_id, answers)

    {:ok, _declined} = EventPlanning.decline_participation(acting(event_id, @other_voter_id))

    {:ok, scheduled} = run(:set_date, event_id)

    {:ok, _declined} =
      event_id
      |> acting(@voter_id)
      |> Map.put(:expected_schedule_event_version, scheduled.schedule_event_version)
      |> EventPlanning.decline_participation()

    {:ok, view} = EventPlanning.get_date_poll(acting(event_id, nil))

    assert Enum.map(view.counted, & &1.value) == [@voter_id]
  end

  defp run(command, event_id, events \\ EctoEventRepository)
  defp run(:set_date, event_id, events), do: set_date(event_id, @no_option_start, events)

  defp run(:cancel, event_id, events),
    do: CancelEvent.run(events, EctoDatePollRepository, acting(event_id, @organizer_id))

  defp compete_before(:set_date, write), do: LateEventRepository.compete_before_set_date(write)
  defp compete_before(:cancel, write), do: LateEventRepository.compete_before_cancel(write)

  defp close_at_deadline! do
    %{closed: 1} =
      CloseDatePollsAtDeadline.run(EctoDatePollRepository, @after_the_deadline, @batch_size)
  end

  defp interested!(event_id, person_id),
    do: {:ok, _participation} = EventPlanning.declare_interest(acting(event_id, person_id))

  defp vote(event_id, person_id, answers) do
    answers = for {option_id, answer} <- answers, do: %{option_id: option_id, answer: answer}

    EventPlanning.vote_on_date_poll(Map.put(acting(event_id, person_id), :answers, answers))
  end

  defp types_after(event_id, version),
    do: for({type, _version, _payload} <- recorded_after(event_id, version), do: type)

  defp set_date(event_id, start, events) do
    schedule = %{starts_at_local: start, time_zone: "Europe/Paris", duration_minutes: 180}

    SetDate.run(
      events,
      EctoDatePollRepository,
      Map.put(acting(event_id, @organizer_id), :schedule, schedule),
      @now
    )
  end

  defp acting(event_id, person_id), do: %{event_id: event_id, acting_person_id: person_id}

  defp poll_state(event_id) do
    {:ok, poll} = EctoDatePollRepository.current(EventId.new!(event_id))
    {poll.status, poll.closed_reason, poll.chosen_option_id}
  end

  # The poll as stored, whichever poll of its event is the current one.
  defp stored_state(poll) do
    Repo.one!(
      from record in DatePollRecord,
        where: record.id == ^poll.id.value,
        select: {record.status, record.closed_reason}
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
  # poll's and its date options'.
  defp picking! do
    event_id = gauging_interest!()
    poll = open!(event_id)
    %{event_id: event_id, poll_id: poll.id.value, options: Enum.map(poll.options, & &1.id.value)}
  end

  defp gauging_interest! do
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

    event_id
  end

  defp open!(event_id, polls \\ EctoDatePollRepository) do
    stated_poll = %{
      options: [%{starts_at_local: @an_option_start}, %{starts_at_local: "2999-06-13T18:00"}],
      duration_minutes: 180,
      time_zone: "Europe/Paris",
      deadline_at_local: "2999-06-09T18:00",
      bump_every_day: false
    }

    {:ok, poll} =
      OpenDatePoll.run(
        EctoEventRepository,
        polls,
        Map.put(acting(event_id, @organizer_id), :poll, stated_poll),
        @now
      )

    poll
  end
end
