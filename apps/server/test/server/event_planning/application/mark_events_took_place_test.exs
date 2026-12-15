defmodule Server.EventPlanning.Application.MarkEventsTookPlaceTest do
  use Server.DataCase, async: true

  import Ecto.Query
  import Server.SnowflakeFixture

  alias Server.DomainEvents.OutboxRow
  alias Server.EventPlanning.Application.CancelEvent
  alias Server.EventPlanning.Application.DraftEvent
  alias Server.EventPlanning.Application.MarkEventsTookPlace
  alias Server.EventPlanning.Application.PublishEvent
  alias Server.EventPlanning.Domain.DomainError
  alias Server.EventPlanning.FailingEventRepository
  alias Server.EventPlanning.ForumChannelsStubs
  alias Server.EventPlanning.Infrastructure.EctoDatePollRepository
  alias Server.EventPlanning.Infrastructure.EctoEventRepository
  alias Server.EventPlanning.Infrastructure.EventRecord
  alias Server.EventPlanning.LateEventRepository

  @now ~U[2026-12-06 12:00:00Z]
  @organizer_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"
  @discord_server_id "1100000000000000001"
  @batch_size 100
  # 18:00 in Paris, for 180 minutes: the event ends at 19:00 UTC.
  @starts_at_local "2027-06-12T18:00"
  @duration_minutes 180
  @ends_at ~U[2027-06-12 19:00:00Z]

  # The status change and its domain event commit together, so a
  # follow-up, such as the prompt for remaining expenses, reads an event
  # that is over.
  test "marks a scheduled event whose end has passed as took place, storing it and recording EventTookPlace" do
    event = publish!()
    event_id = event.id.value
    after_its_end = DateTime.add(@ends_at, 1, :second)
    expected_recorded = [{"EventTookPlace", %{"event_id" => event_id}}]

    outcome = MarkEventsTookPlace.run(EctoEventRepository, after_its_end, @batch_size)

    assert {outcome.marked, stored_status(event), recorded("EventTookPlace")} ==
             {1, :took_place, expected_recorded}
  end

  # The archiving delay runs from the instant the run marked it, its own
  # current instant, not from the event's end: an event whose end passed
  # while the server was down is marked late and still gets all of it.
  test "stores the run's instant as the instant the event took place" do
    event = publish!()
    marked_late = DateTime.add(@ends_at, 5, :hour)

    %{marked: 1} = MarkEventsTookPlace.run(EctoEventRepository, marked_late, @batch_size)

    # The store keeps microseconds, whatever precision the instant had.
    {:ok, stored} = EctoEventRepository.fetch(event.id)
    assert DateTime.compare(stored.took_place_at, marked_late) == :eq
  end

  # A backlog, such as the events that ended while the server was down,
  # is read a batch at a time, so no one read loads it whole.
  test "marks every scheduled event that ended, batch after batch" do
    batch_size = 1
    events = for _n <- 1..3, do: publish!()
    after_their_end = DateTime.add(@ends_at, 1, :second)
    expected_statuses = [:took_place, :took_place, :took_place]

    outcome = MarkEventsTookPlace.run(EctoEventRepository, after_their_end, batch_size)

    assert {outcome.marked, Enum.map(events, &stored_status/1)} == {3, expected_statuses}
  end

  # The event that has been over longest has waited longest for its
  # follow-ups. The later one is drafted first, so the order stored is
  # not the order of the ends.
  test "marks the event whose end passed first, first" do
    later = publish!("2027-06-12T19:00")
    earlier = publish!(@starts_at_local)
    after_their_end = ~U[2027-06-12 20:00:01Z]

    expected_recorded = [
      {"EventTookPlace", %{"event_id" => earlier.id.value}},
      {"EventTookPlace", %{"event_id" => later.id.value}}
    ]

    _outcome = MarkEventsTookPlace.run(EctoEventRepository, after_their_end, @batch_size)

    assert recorded("EventTookPlace") == expected_recorded
  end

  # Each event is marked in a transaction of its own. The one that fails
  # ends first, so it heads every batch read after it while it stays
  # scheduled: the run must still go past it, to the others, and end.
  test "marks the other events when marking one fails, and reports the one that failed" do
    batch_size = 1
    failing = publish!(@starts_at_local)
    other = publish!("2027-06-12T19:00")
    after_their_end = ~U[2027-06-12 20:00:01Z]
    :ok = FailingEventRepository.fail_marking(failing.id.value)

    outcome = MarkEventsTookPlace.run(FailingEventRepository, after_their_end, batch_size)

    assert {outcome.marked, Enum.map(outcome.failed, & &1.event_id), stored_status(failing),
            stored_status(other)} == {1, [failing.id.value], :scheduled, :took_place}
  end

  # A stored event the domain no longer takes, as a time zone dropped
  # from the time zone database, or a row written past the repository,
  # would: written here with SQL. It ends first, so it heads every batch
  # read while it stays scheduled: the run must report it, naming it, and
  # read on past it, to the others, rather than stop at it every run.
  test "reports a stored event the domain no longer takes as failed, and marks the events after it" do
    batch_size = 1
    unreadable = publish!(@starts_at_local)
    other = publish!("2027-06-12T19:00")
    unreadable_id = unreadable.id.value
    after_their_end = ~U[2027-06-12 20:00:01Z]

    Repo.query!(
      "UPDATE event_planning.events SET time_zone = 'Mars/Olympus_Mons' WHERE id = $1",
      [Ecto.UUID.dump!(unreadable_id)]
    )

    outcome = MarkEventsTookPlace.run(EctoEventRepository, after_their_end, batch_size)

    assert %{
             marked: 1,
             failed: [%{event_id: ^unreadable_id, kind: :error, reason: %DomainError{}}],
             stopped_by: nil
           } = outcome

    assert {stored_status_column(unreadable), stored_status(other)} == {:scheduled, :took_place}
  end

  # Postgres goes away after the first batch committed: the read of the
  # next one fails. The event marked before is stored, with its
  # EventTookPlace, so the run must still report it, for the caller to
  # log and count, with the failure that stopped it, not lose both.
  test "reports what a run marked before a read failed, and the failure that stopped it" do
    batch_size = 1
    marked_first = publish!(@starts_at_local)
    left_scheduled = publish!("2027-06-12T19:00")
    after_their_end = ~U[2027-06-12 20:00:01Z]
    reads_before = 1
    read_failure = %DBConnection.ConnectionError{message: "the connection to Postgres was lost"}
    :ok = FailingEventRepository.fail_reading(reads_before, fn -> raise read_failure end)

    outcome = MarkEventsTookPlace.run(FailingEventRepository, after_their_end, batch_size)

    assert %{
             marked: 1,
             failed: [],
             stopped_by: %{event_id: nil, kind: :error, reason: ^read_failure}
           } =
             outcome

    assert {stored_status(marked_first), stored_status(left_scheduled)} ==
             {:took_place, :scheduled}
  end

  # The repository's read and the domain agree on which events ended, so
  # only a repository that reads past the run's instant, as this one does,
  # hands the run an event under way: the domain refuses to mark it, and
  # the run reports the refusal, with its reason, as a failure of that
  # event, which stays scheduled.
  test "reports an event the domain refuses to mark as failed, with the refusal's reason" do
    event = publish!()
    under_way = DateTime.add(@ends_at, -1, :second)
    after_its_end = DateTime.add(@ends_at, 1, :second)
    :ok = FailingEventRepository.read_at(after_its_end)
    expected_failed = [%{event_id: event.id.value, kind: :refused, reason: :not_ended}]

    outcome = MarkEventsTookPlace.run(FailingEventRepository, under_way, @batch_size)

    assert {outcome, stored_status(event)} ==
             {%{marked: 0, failed: expected_failed, stopped_by: nil}, :scheduled}
  end

  # An organizer cancels the event between the run's read of it, ended
  # and scheduled, and its mark: the cancel took the row first, so the
  # event stays cancelled, as its post says, and never took place.
  test "skips an event a cancel overtook between the run's read and its mark, recording no EventTookPlace" do
    event = publish!()
    after_its_end = DateTime.add(@ends_at, 1, :second)
    cancel = %{event_id: event.id.value, acting_person_id: @organizer_id}

    LateEventRepository.compete_before_mark(fn ->
      CancelEvent.run(EctoEventRepository, EctoDatePollRepository, cancel)
    end)

    outcome = MarkEventsTookPlace.run(LateEventRepository, after_its_end, @batch_size)

    assert {outcome, stored_status(event), recorded("EventTookPlace")} ==
             {%{marked: 0, failed: [], stopped_by: nil}, :cancelled, []}
  end

  # The event's date changes between the run's read of it, ended, and its
  # mark, as a reschedule committing then would (written with SQL, since
  # no use case changes a date yet): the run decided on a date that is no
  # longer the event's, so it leaves the event scheduled, for the next run
  # to judge by its new date.
  for {label, new_date} <- [
        {"start", "starts_at = starts_at + make_interval(days => 1)"},
        {"duration", "duration_minutes = duration_minutes + 60"}
      ] do
    test "skips an event whose #{label} changed between the run's read and its mark, recording no EventTookPlace" do
      event = publish!()
      after_its_end = DateTime.add(@ends_at, 1, :second)

      LateEventRepository.compete_before_mark(fn ->
        Repo.query!(
          "UPDATE event_planning.events SET #{unquote(new_date)} WHERE id = $1",
          [Ecto.UUID.dump!(event.id.value)]
        )
      end)

      outcome = MarkEventsTookPlace.run(LateEventRepository, after_its_end, @batch_size)

      assert {outcome, stored_status(event), recorded("EventTookPlace")} ==
               {%{marked: 0, failed: [], stopped_by: nil}, :scheduled, []}
    end
  end

  # The ends are compared in UTC: the wall time of an instant in another
  # zone would move the cutoff by its offset.
  test "refuses a current instant outside UTC" do
    in_paris = DateTime.shift_zone!(@ends_at, "Europe/Paris")

    assert_raise FunctionClauseError, fn ->
      MarkEventsTookPlace.run(EctoEventRepository, in_paris, @batch_size)
    end
  end

  # Only a scheduled event is marked, once its end has passed: one under
  # way has not taken place yet, a tentative date says nothing, a draft
  # was never published and a cancelled event is off.
  for {label, setup, now, expected_status} <- [
        {"a scheduled event under way", :scheduled, ~U[2027-06-12 18:59:59Z], :scheduled},
        {"a scheduled event at its end", :scheduled, ~U[2027-06-12 19:00:00Z], :scheduled},
        {"an event gauging interest whose tentative date ended", :gauging_interest,
         ~U[2027-06-12 19:00:01Z], :gauging_interest},
        {"a draft whose date ended", :draft, ~U[2027-06-12 19:00:01Z], :draft},
        {"a cancelled event whose date ended", :cancelled, ~U[2027-06-12 19:00:01Z], :cancelled}
      ] do
    test "leaves #{label} as it is, recording nothing" do
      event = given(unquote(setup))

      outcome =
        MarkEventsTookPlace.run(EctoEventRepository, unquote(Macro.escape(now)), @batch_size)

      assert {outcome, stored_status(event), recorded("EventTookPlace")} ==
               {%{marked: 0, failed: [], stopped_by: nil}, unquote(expected_status), []}
    end
  end

  defp given(:scheduled), do: publish!()
  defp given(:draft), do: draft!(@starts_at_local)

  defp given(:gauging_interest) do
    draft = draft!(@starts_at_local, "call_for_interest")

    {:ok, published} =
      PublishEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        %{event_id: draft.id.value, acting_person_id: @organizer_id},
        @now
      )

    published
  end

  defp given(:cancelled) do
    event = publish!()

    {:ok, cancelled} =
      CancelEvent.run(EctoEventRepository, EctoDatePollRepository, %{
        event_id: event.id.value,
        acting_person_id: @organizer_id
      })

    cancelled
  end

  defp stored_status(event) do
    {:ok, stored} = EctoEventRepository.fetch(event.id)
    stored.status
  end

  # The status as stored, for an event the repository can no longer read.
  defp stored_status_column(event),
    do:
      Repo.one!(
        from record in EventRecord, where: record.id == ^event.id.value, select: record.status
      )

  defp recorded(type),
    do:
      Repo.all(
        from row in OutboxRow,
          where: row.type == ^type,
          order_by: [row.transaction_id, row.sequence],
          select: {row.type, row.payload}
      )

  defp publish!(starts_at_local \\ @starts_at_local) do
    draft = draft!(starts_at_local)

    {:ok, published} =
      PublishEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        %{event_id: draft.id.value, acting_person_id: @organizer_id},
        @now
      )

    published
  end

  defp draft!(starts_at_local, mode \\ "fixed_date") do
    {:ok, event, :drafted} =
      DraftEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        %{
          acting_person_id: @organizer_id,
          idempotency_key: "discord-interaction:" <> unique_snowflake(),
          discord_server_id: @discord_server_id,
          title: "Picnic by the lake",
          description: "Bring something to share.",
          mode: mode,
          schedule: %{
            starts_at_local: starts_at_local,
            time_zone: "Europe/Paris",
            duration_minutes: @duration_minutes
          }
        },
        @now
      )

    event
  end
end
