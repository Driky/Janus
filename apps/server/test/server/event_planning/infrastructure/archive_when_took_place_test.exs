defmodule Server.EventPlanning.Infrastructure.ArchiveWhenTookPlaceTest do
  # Runs apart from the async tests (async: false): its log tests raise
  # the global log level to info.
  use Server.DataCase, async: false

  import Ecto.Query
  import ExUnit.CaptureLog

  import Server.SnowflakeFixture

  alias Server.DomainEvents.{Consumer, ConsumerPositions, Feed, OutboxRow, Position, StoredEvent}
  alias Server.EventPlanning.Application.DraftEvent
  alias Server.EventPlanning.Application.MarkEventsTookPlace
  alias Server.EventPlanning.Application.PublishEvent
  alias Server.EventPlanning.ForumChannelsStubs
  alias Server.EventPlanning.Infrastructure.ArchiveWhenTookPlace
  alias Server.EventPlanning.Infrastructure.EctoEventRepository

  @now ~U[2026-12-06 12:00:00Z]
  @organizer_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"
  # The draft starts at 18:00 in Paris, 16:00 UTC, for 180 minutes.
  @after_its_end ~U[2027-06-12 19:00:01Z]
  @batch_size 100

  # No expense is recorded yet, so every event that took place has none,
  # and is archived as soon as the policy reads its EventTookPlace.
  test "archives the event an EventTookPlace names" do
    event = publish!()
    event_took_place = mark_took_place!(event)

    :ok = ArchiveWhenTookPlace.handle(event_took_place)

    {:ok, stored} = EctoEventRepository.fetch(event.id)
    assert stored.status == :done
  end

  test "logs at info each event it archived" do
    previous_level = Logger.level()
    Logger.configure(level: :info)
    on_exit(fn -> Logger.configure(level: previous_level) end)
    event = publish!()
    event_took_place = mark_took_place!(event)

    expected_line =
      "[info] archived event #{event.id.value}, which took place with no expenses: it is done"

    log = capture_log([level: :info], fn -> ArchiveWhenTookPlace.handle(event_took_place) end)

    assert log =~ expected_line
  end

  test "emits a telemetry event for each event it archived" do
    archived_event = [:server, :event_planning, :archiving, :archived]
    telemetry_ref = :telemetry_test.attach_event_handlers(self(), [archived_event])
    on_exit(fn -> :telemetry.detach(telemetry_ref) end)
    event = publish!()
    event_took_place = mark_took_place!(event)
    expected_metadata = %{event_id: event.id.value}

    :ok = ArchiveWhenTookPlace.handle(event_took_place)

    assert_received {^archived_event, ^telemetry_ref, %{count: 1}, ^expected_metadata}
  end

  # Only a row written past the repository, or a later status, makes the
  # event an EventTookPlace names anything but Took place or Done: the
  # refusal is logged, and the consumer moves past it, since handling it
  # again would be refused the same way. A scheduled event stands for one.
  test "logs an error naming an event the domain refused to archive, and deals with its EventTookPlace" do
    event = publish!()
    event_took_place = stored_event_took_place(event.id.value)

    expected_line =
      "[error] archiving event #{event.id.value}, which an EventTookPlace names, was " <>
        "refused, not_took_place: it is left as it is"

    {result, log} = with_log(fn -> ArchiveWhenTookPlace.handle(event_took_place) end)

    assert {result, log =~ expected_line} == {:ok, true}
  end

  # Only a row written past the repository names an event by an ID that
  # is no EventId: the domain refuses it as an ID no event has, and the
  # consumer moves past it rather than crash on it until it is parked.
  test "logs an error naming an ID that is not an EventId, and deals with its EventTookPlace" do
    not_an_event_id = "0193a3b4-7c1e-4d2f-8a9b-0c1d2e3f4a5c"
    event_took_place = stored_event_took_place(not_an_event_id)

    expected_line =
      "[error] archiving event #{not_an_event_id}, which an EventTookPlace names, was " <>
        "refused, not_found: it is left as it is"

    {result, log} = with_log(fn -> ArchiveWhenTookPlace.handle(event_took_place) end)

    assert {result, log =~ expected_line} == {:ok, true}
  end

  # The contract of EventTookPlace requires its event_id, so only a row
  # written past the repository lacks it: no event can be archived for it,
  # and handling it again would find none the same way, so the consumer
  # moves past it, and the log names it for a Janus admin.
  test "logs an error naming the envelope ID of an EventTookPlace that names no event, and deals with it" do
    envelope_id = "0193f1a2-7b3c-7def-8123-000000000003"

    event_took_place = %StoredEvent{
      transaction_id: 742,
      sequence: 18,
      event_id: envelope_id,
      event_version: nil,
      type: "EventTookPlace",
      occurred_at: @now,
      payload: %{}
    }

    expected_line =
      "[error] the EventTookPlace of envelope ID #{envelope_id} names no event, so none is " <>
        "archived for it: it is left as it is"

    {result, log} = with_log(fn -> ArchiveWhenTookPlace.handle(event_took_place) end)

    assert {result, log =~ expected_line} == {:ok, true}
  end

  # Delivery is at least once: a crash before the checkpoint's save, a
  # replay or a cleared checkpoint hands the same EventTookPlace on again.
  test "deals with an EventTookPlace whose event is done already, archiving nothing more" do
    event = publish!()
    event_took_place = mark_took_place!(event)
    :ok = ArchiveWhenTookPlace.handle(event_took_place)

    assert ArchiveWhenTookPlace.handle(event_took_place) == :ok
  end

  # The whole way, as the composition root runs it: the scheduler marks
  # the event, its commit wakes the consumer, which archives it.
  test "archives an event once the scheduler marked it, run by a durable consumer of the outbox" do
    consumer = "test:archive_when_took_place_#{System.unique_integer([:positive])}"
    event = publish!()
    :ok = ConsumerPositions.save(consumer, Feed.last_position())

    pid =
      start_supervised!(
        {Consumer, consumer: consumer, handler: ArchiveWhenTookPlace, poll_interval: 60_000}
      )

    _state = :sys.get_state(pid)
    %{marked: 1} = MarkEventsTookPlace.run(EctoEventRepository, @after_its_end, @batch_size)
    _state = :sys.get_state(pid)

    {:ok, stored} = EctoEventRepository.fetch(event.id)
    assert stored.status == :done
  end

  # Two servers side by side during a rolling deploy both run the
  # consumer, and may both hand the same EventTookPlace to the policy:
  # archiving is conditional, so the event records one EventArchived, and
  # the checkpoint ends past it whichever server saves last (at the
  # EventArchived itself when a consumer read it after the other recorded
  # it, so the test asks only that it is not before the EventTookPlace).
  # It does not pin the forward-only checkpoint save: a replacing save
  # would pass it too. The consumer's test of a server overtaken by
  # another (`OvertakingFeed`) pins that.
  test "archives an event once when two durable consumers of the same name catch up at once" do
    consumer = "test:archive_when_took_place_#{System.unique_integer([:positive])}"
    event = publish!()
    expected_archived = 1
    :ok = ConsumerPositions.save(consumer, Feed.last_position())
    event_took_place = mark_took_place!(event)
    took_place_at = Position.of(event_took_place)

    _outcomes =
      [
        Task.async(fn -> Consumer.catch_up(consumer, ArchiveWhenTookPlace) end),
        Task.async(fn -> Consumer.catch_up(consumer, ArchiveWhenTookPlace) end)
      ]
      |> Task.await_many()

    archived =
      Repo.one(
        from row in OutboxRow,
          where: row.type == "EventArchived" and row.payload["event_id"] == ^event.id.value,
          select: count()
      )

    {:ok, checkpoint} = ConsumerPositions.fetch(consumer)

    assert {archived, Position.compare(checkpoint, took_place_at) in [:eq, :gt]} ==
             {expected_archived, true}
  end

  # The consumer hands the policy every domain event of the outbox.
  test "leaves every other domain event alone" do
    event = publish!()

    event_published = %StoredEvent{
      transaction_id: 742,
      sequence: 18,
      event_id: "0193f1a2-7b3c-7def-8123-000000000001",
      event_version: 2,
      type: "EventPublished",
      occurred_at: @now,
      payload: %{"event_id" => event.id.value}
    }

    :ok = ArchiveWhenTookPlace.handle(event_published)

    {:ok, stored} = EctoEventRepository.fetch(event.id)
    assert stored.status == :scheduled
  end

  defp stored_event_took_place(event_id) do
    %StoredEvent{
      transaction_id: 742,
      sequence: 18,
      event_id: "0193f1a2-7b3c-7def-8123-000000000002",
      event_version: 3,
      type: "EventTookPlace",
      occurred_at: @now,
      payload: %{"event_id" => event_id}
    }
  end

  # The EventTookPlace the scheduler recorded for `event`, as the outbox
  # stores it.
  defp mark_took_place!(event) do
    before = Feed.last_position()
    %{marked: 1} = MarkEventsTookPlace.run(EctoEventRepository, @after_its_end, @batch_size)
    {stored, _horizon} = Feed.list_after(before, @batch_size)

    Enum.find(
      stored,
      &(&1.type == "EventTookPlace" and &1.payload["event_id"] == event.id.value)
    )
  end

  defp publish! do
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
          mode: "fixed_date",
          schedule: %{
            starts_at_local: "2027-06-12T18:00",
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
