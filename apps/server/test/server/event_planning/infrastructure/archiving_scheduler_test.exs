defmodule Server.EventPlanning.Infrastructure.ArchivingSchedulerTest do
  # Runs apart from the async tests (async: false): the scheduler's process
  # reads and writes through the test's own transaction, in shared sandbox
  # mode, and the log handler that forwards lines is global.
  use Server.DataCase, async: false

  import ExUnit.CaptureLog
  import Server.SnowflakeFixture

  alias Server.EventPlanning.Application.DraftEvent
  alias Server.EventPlanning.Application.MarkEventsTookPlace
  alias Server.EventPlanning.Application.PublishEvent
  alias Server.EventPlanning.FailingEventRepository
  alias Server.EventPlanning.ForumChannelsStubs
  alias Server.EventPlanning.Infrastructure.ArchivingScheduler
  alias Server.EventPlanning.Infrastructure.EctoEventRepository

  @now ~U[2026-12-06 12:00:00Z]
  @organizer_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"
  @batch_size 100
  @archiving_delay :timer.hours(48)
  @archived_event [:server, :event_planning, :archiving, :archived]
  # 18:00 in Paris, for 180 minutes: the events end at 19:00 UTC, and are
  # marked as took place a second later.
  @took_place_at ~U[2027-06-12 19:00:01Z]
  # A second after their archiving delay has passed.
  @after_their_delay ~U[2027-06-14 19:00:02Z]

  describe "archive/1" do
    test "emits a telemetry event with how many events it archived" do
      telemetry_ref = :telemetry_test.attach_event_handlers(self(), [@archived_event])
      on_exit(fn -> :telemetry.detach(telemetry_ref) end)
      _events = took_place!([publish!(), publish!()])

      _outcome = archive(@after_their_delay)

      assert_received {@archived_event, ^telemetry_ref, %{count: 2}, _metadata}
    end

    test "logs at info how many events it archived, and at what instant" do
      previous_level = Logger.level()
      Logger.configure(level: :info)
      on_exit(fn -> Logger.configure(level: previous_level) end)
      _events = took_place!([publish!(), publish!()])

      expected_line =
        "[info] archived 2 events that took place, their archiving delay having passed at " <>
          DateTime.to_iso8601(@after_their_delay)

      log = capture_log([level: :info], fn -> archive(@after_their_delay) end)

      assert log =~ expected_line
    end

    # The job runs every minute: a line for every run that found nothing
    # to archive would bury the ones that say something.
    test "logs nothing at info when no event is due" do
      previous_level = Logger.level()
      Logger.configure(level: :info)
      on_exit(fn -> Logger.configure(level: previous_level) end)

      log = capture_log([level: :info], fn -> archive(@after_their_delay) end)

      refute log =~ "archived"
    end

    # The archiving of one event fails: it is logged, as an error, naming
    # the event, which stays took place for the next run, and the others
    # are archived all the same.
    test "logs an error naming each event it could not archive, and archives the others" do
      [failing, _other] = took_place!([publish!(), publish!()])
      :ok = FailingEventRepository.fail_archiving(failing.id.value)

      expected_line =
        "[error] archiving event #{failing.id.value} failed; the next run tries it again:"

      log =
        capture_log(fn ->
          assert %{archived: 1} = archive(@after_their_delay, events: FailingEventRepository)
        end)

      assert log =~ expected_line
    end

    # The database goes away as the run archives its first event (SQLSTATE
    # 08006, as for a lost connection, from a trigger created in the
    # test's transaction): every event after it would fail the same way,
    # so the run stops there, with one warning naming the event, and the
    # next run tries them all again. Both are marked at the same instant,
    # so the one drafted first, whose EventId is lower, is read first.
    test "stops a run at the first event it could not archive because the database is away, warning once" do
      [failing, left_took_place] = took_place!([publish!(), publish!()])
      :ok = fail_archiving!(failing.id.value, "connection_failure")
      expected_warnings = 1

      expected_line =
        "[warning] archiving event #{failing.id.value} could not run, the database is away; " <>
          "the run stops there, and the next one tries again:"

      log = capture_log(fn -> archive(@after_their_delay) end)

      warnings = Regex.scan(~r/\[warning\] archiving .* could not run, the database is away/, log)

      assert {length(warnings), log =~ expected_line, stored_status(left_took_place)} ==
               {expected_warnings, true, :took_place}
    end
  end

  defp archive(now, options \\ []) do
    ArchivingScheduler.archive(
      [now: now, batch_size: @batch_size, archive_after: @archiving_delay] ++ options
    )
  end

  defp stored_status(event) do
    {:ok, stored} = EctoEventRepository.fetch(event.id)
    stored.status
  end

  # Makes the update of the event with the ID raise the Postgres error
  # `error_code` (a condition name, such as connection_failure), from a
  # trigger created in the test's transaction, which rolls back with it.
  defp fail_archiving!(event_id, error_code) do
    _created =
      Repo.query!("""
      CREATE FUNCTION event_planning.fail_archiving() RETURNS trigger LANGUAGE plpgsql AS $$
      BEGIN
        RAISE EXCEPTION 'the update of the event failed' USING ERRCODE = '#{error_code}';
      END
      $$
      """)

    _created =
      Repo.query!(
        "CREATE TRIGGER fail_archiving BEFORE UPDATE ON event_planning.events " <>
          "FOR EACH ROW WHEN (OLD.id = '#{event_id}') " <>
          "EXECUTE FUNCTION event_planning.fail_archiving()"
      )

    :ok
  end

  defp took_place!(events) do
    %{marked: marked} = MarkEventsTookPlace.run(EctoEventRepository, @took_place_at, @batch_size)
    ^marked = length(events)
    events
  end

  defp publish!(starts_at_local \\ "2027-06-12T18:00") do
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
