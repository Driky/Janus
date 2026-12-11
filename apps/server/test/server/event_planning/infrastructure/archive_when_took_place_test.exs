defmodule Server.EventPlanning.Infrastructure.ArchiveWhenTookPlaceTest do
  # Runs apart from the async tests (async: false): its log tests raise
  # the global log level to info.
  use Server.DataCase, async: false

  import ExUnit.CaptureLog

  import Server.SnowflakeFixture

  alias Server.DomainEvents.{Feed, StoredEvent}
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

  # Delivery is at least once: a crash before the checkpoint's save, a
  # replay or a cleared checkpoint hands the same EventTookPlace on again.
  test "deals with an EventTookPlace whose event is done already, archiving nothing more" do
    event = publish!()
    event_took_place = mark_took_place!(event)
    :ok = ArchiveWhenTookPlace.handle(event_took_place)

    assert ArchiveWhenTookPlace.handle(event_took_place) == :ok
  end

  # The consumer hands the policy every domain event of the outbox.
  test "leaves every other domain event alone" do
    event = publish!()

    event_published = %StoredEvent{
      transaction_id: 742,
      sequence: 18,
      event_id: "0193f1a2-7b3c-7def-8123-000000000001",
      type: "EventPublished",
      occurred_at: @now,
      payload: %{"event_id" => event.id.value}
    }

    :ok = ArchiveWhenTookPlace.handle(event_published)

    {:ok, stored} = EctoEventRepository.fetch(event.id)
    assert stored.status == :scheduled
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
