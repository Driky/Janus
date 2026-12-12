defmodule Server.EventPlanning.Application.ArchiveDueEventsTest do
  use Server.DataCase, async: true

  import Ecto.Query
  import Server.SnowflakeFixture

  alias Server.DomainEvents.OutboxRow
  alias Server.EventPlanning.Application.ArchiveDueEvents
  alias Server.EventPlanning.Application.DraftEvent
  alias Server.EventPlanning.Application.MarkEventsTookPlace
  alias Server.EventPlanning.Application.PublishEvent
  alias Server.EventPlanning.FailingEventRepository
  alias Server.EventPlanning.ForumChannelsStubs
  alias Server.EventPlanning.Infrastructure.EctoEventRepository
  alias Server.EventPlanning.LateEventRepository

  @now ~U[2026-12-06 12:00:00Z]
  @organizer_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"
  @discord_server_id "1100000000000000001"
  @batch_size 100
  @archiving_delay :timer.hours(48)
  # 18:00 in Paris, for 180 minutes: the event ends at 19:00 UTC, and the
  # scheduler marks it as took place a second later.
  @starts_at_local "2027-06-12T18:00"
  @took_place_at ~U[2027-06-12 19:00:01Z]
  @due_at ~U[2027-06-14 19:00:01Z]

  # The archiving delay leaves room for remaining expenses: an event that
  # took place stays so until it has passed, and the first run after it
  # archives the event, Done, recording EventArchived in the same
  # transaction. A delay ending at the run's instant has not passed.
  for {label, seconds_from_due, expected_status, expected_archived} <- [
        {"a second before its archiving delay has passed", -1, :took_place, 0},
        {"as its archiving delay ends", 0, :took_place, 0},
        {"a second after its archiving delay has passed", 1, :done, 1}
      ] do
    test "archives an event that took place only once its archiving delay has passed: #{label}" do
      event = took_place!()
      now = DateTime.add(@due_at, unquote(seconds_from_due), :second)
      expected_status = unquote(expected_status)
      expected_archived = unquote(expected_archived)

      expected_recorded =
        List.duplicate({"EventArchived", %{"event_id" => event.id.value}}, expected_archived)

      outcome = ArchiveDueEvents.run(EctoEventRepository, now, @archiving_delay, @batch_size)

      assert {outcome, stored_status(event), recorded("EventArchived")} ==
               {%{archived: expected_archived, failed: [], stopped_by: nil}, expected_status,
                expected_recorded}
    end
  end

  # Two servers side by side, as a rolling deploy runs the old and the
  # new one together: the other one archives the event between this run's
  # read of it and its archiving. The repository stores an archiving only
  # while the event still took place, so this run skips it, failing
  # nothing, and the event records one EventArchived.
  test "skips an event another archiving overtook between the run's read and its archiving, recording no second EventArchived" do
    event = took_place!()
    now = DateTime.add(@due_at, 1, :second)
    expected_recorded = [{"EventArchived", %{"event_id" => event.id.value}}]

    LateEventRepository.compete_before_archive(fn ->
      ArchiveDueEvents.run(EctoEventRepository, now, @archiving_delay, @batch_size)
    end)

    outcome = ArchiveDueEvents.run(LateEventRepository, now, @archiving_delay, @batch_size)

    assert {outcome, stored_status(event), recorded("EventArchived")} ==
             {%{archived: 0, failed: [], stopped_by: nil}, :done, expected_recorded}
  end

  # Nothing but the stored event decides: a run whose archiving of an
  # event failed (or a server that stopped before it archived it) leaves
  # it took place, and the next run reads it again and archives it.
  test "archives at the next run an event whose archiving failed in a run before" do
    event = took_place!()
    now = DateTime.add(@due_at, 1, :second)
    next_run = DateTime.add(now, 1, :minute)
    :ok = FailingEventRepository.fail_archiving(event.id.value)

    %{archived: 0, failed: [_failed]} =
      ArchiveDueEvents.run(FailingEventRepository, now, @archiving_delay, @batch_size)

    outcome = ArchiveDueEvents.run(EctoEventRepository, next_run, @archiving_delay, @batch_size)

    assert {outcome.archived, stored_status(event)} == {1, :done}
  end

  # An event archived already is never read again: it stays Done, and
  # records nothing more.
  test "leaves an event done already as it is, recording nothing more" do
    event = took_place!()
    now = DateTime.add(@due_at, 1, :second)
    next_run = DateTime.add(now, 1, :minute)
    %{archived: 1} = ArchiveDueEvents.run(EctoEventRepository, now, @archiving_delay, @batch_size)
    expected_recorded = [{"EventArchived", %{"event_id" => event.id.value}}]

    outcome = ArchiveDueEvents.run(EctoEventRepository, next_run, @archiving_delay, @batch_size)

    assert {outcome, stored_status(event), recorded("EventArchived")} ==
             {%{archived: 0, failed: [], stopped_by: nil}, :done, expected_recorded}
  end

  # The one marked first has waited longest. The later one is drafted
  # first, so the order stored is not the order of the markings.
  test "archives the event marked as took place first, first" do
    later = publish!("2027-06-12T19:00")
    earlier = took_place!()
    later_took_place_at = DateTime.add(@took_place_at, 1, :hour)
    %{marked: 1} = MarkEventsTookPlace.run(EctoEventRepository, later_took_place_at, @batch_size)
    now = DateTime.add(later_took_place_at, @archiving_delay + 1_000, :millisecond)

    expected_recorded = [
      {"EventArchived", %{"event_id" => earlier.id.value}},
      {"EventArchived", %{"event_id" => later.id.value}}
    ]

    _outcome = ArchiveDueEvents.run(EctoEventRepository, now, @archiving_delay, @batch_size)

    assert recorded("EventArchived") == expected_recorded
  end

  defp stored_status(event) do
    {:ok, stored} = EctoEventRepository.fetch(event.id)
    stored.status
  end

  defp recorded(type),
    do:
      Repo.all(
        from row in OutboxRow,
          where: row.type == ^type,
          order_by: [row.transaction_id, row.sequence],
          select: {row.type, row.payload}
      )

  defp took_place!(starts_at_local \\ @starts_at_local) do
    event = publish!(starts_at_local)
    %{marked: 1} = MarkEventsTookPlace.run(EctoEventRepository, @took_place_at, @batch_size)
    event
  end

  defp publish!(starts_at_local) do
    {:ok, draft, :drafted} =
      DraftEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        %{
          acting_person_id: @organizer_id,
          idempotency_key: "discord-interaction:" <> unique_snowflake(),
          discord_server_id: @discord_server_id,
          title: "Picnic by the lake",
          description: "Bring something to share.",
          mode: "fixed_date",
          schedule: %{
            starts_at_local: starts_at_local,
            time_zone: "Europe/Paris",
            duration_minutes: 180
          }
        },
        @now
      )

    {:ok, published} =
      PublishEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        %{event_id: draft.id.value, acting_person_id: @organizer_id},
        @now
      )

    published
  end
end
