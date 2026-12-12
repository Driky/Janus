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
  alias Server.Test.LogForwarder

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
  # The day after @now, so drafting takes it, long gone when a test runs,
  # and an instant it took place whose archiving delay has long passed.
  @ended_long_ago "2026-12-07T18:00"
  @took_place_long_ago ~U[2026-12-07 22:00:00Z]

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

  describe "the scheduler's process" do
    # The process archives at the current instant: an event that took place
    # the day after @now has been due for a long time when the test runs.
    test "archives once the first run is due, then again at every interval" do
      telemetry_ref = :telemetry_test.attach_event_handlers(self(), [@archived_event])
      on_exit(fn -> :telemetry.detach(telemetry_ref) end)
      wait = 2_000
      _first = took_place_long_ago!()

      start_supervised!(
        {ArchivingScheduler,
         interval: 50, first_run: 0, batch_size: @batch_size, archive_after: @archiving_delay}
      )

      assert_receive {@archived_event, ^telemetry_ref, %{count: 1}, _metadata}, wait
      _second = took_place_long_ago!()
      assert_receive {@archived_event, ^telemetry_ref, %{count: 1}, _metadata}, wait
    end

    # The run's read raises the error Postgres gives for a lost connection
    # (SQLSTATE 08006): the events' table is put behind a view that calls
    # a function raising it, in the test's transaction, which the process
    # shares and which rolls back with the test. Replacing the function
    # brings the database back: the event left took place is archived at
    # the next interval, as after a restart.
    test "logs a warning when the database is away, and archives at the next interval" do
      telemetry_ref = :telemetry_test.attach_event_handlers(self(), [@archived_event])
      on_exit(fn -> :telemetry.detach(telemetry_ref) end)
      :ok = LogForwarder.forward_to_self()
      wait = 2_000
      interval = 10

      expected_line =
        "archiving events that took place could not run, the database is away; the next " <>
          "run tries again:"

      _event = took_place_long_ago!()
      :ok = make_database_away!()

      capture_log(fn ->
        scheduler =
          start_supervised!(
            {ArchivingScheduler,
             interval: interval,
             first_run: 0,
             batch_size: @batch_size,
             archive_after: @archiving_delay}
          )

        assert_receive {:log, :warning, ^expected_line <> _cause, ^scheduler}, wait
        :ok = bring_database_back!()
        assert_receive {@archived_event, ^telemetry_ref, %{count: 1}, _metadata}, wait
      end)
    end

    # A failure the database will give again, such as a missing table or
    # grant, is no reason to restart the process: it waits for the next
    # interval, logging the failure each time, as an error. Two failures
    # logged by the process first started show it outlived the first.
    @tag :takes_a_table_away
    test "logs an error when a run fails otherwise, and keeps running" do
      :ok = LogForwarder.forward_to_self()
      wait = 2_000
      interval = 10
      expected_line = "archiving events that took place failed; the next run tries again:"
      _renamed = Repo.query!("ALTER TABLE event_planning.events RENAME TO events_gone")

      log =
        capture_log(fn ->
          scheduler =
            start_supervised!(
              {ArchivingScheduler,
               interval: interval,
               first_run: 0,
               batch_size: @batch_size,
               archive_after: @archiving_delay}
            )

          assert_receive {:log, :error, ^expected_line <> _first_cause, ^scheduler}, wait
          assert_receive {:log, :error, ^expected_line <> _second_cause, ^scheduler}, wait
        end)

      refute log =~ "terminating"
    end
  end

  describe "configuration" do
    # An event is archived within a minute of its archiving delay, 48
    # hours after it was marked as took place, which leaves room for its
    # remaining expenses, and soon after a start, so one whose delay
    # passed while the server was down is archived once it is back. The
    # tests turn the process off and call archive/1 themselves, so a run
    # of the application's own never archives their events.
    test "runs every minute, first 10 seconds after the start, 100 events a read, archives 48 hours after an event took place, and is off in the tests" do
      expected = [
        archive_after: 172_800_000,
        batch_size: 100,
        enabled: false,
        first_run: 10_000,
        interval: 60_000
      ]

      options = Application.fetch_env!(:janus_server, ArchivingScheduler)

      assert Enum.sort(options) == expected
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

  defp make_database_away! do
    _renamed = Repo.query!("ALTER TABLE event_planning.events RENAME TO events_behind")

    :ok =
      set_database_away!(
        "RAISE EXCEPTION 'the connection to the database was lost' " <>
          "USING ERRCODE = 'connection_failure';"
      )

    _created =
      Repo.query!(
        "CREATE VIEW event_planning.events AS SELECT * FROM event_planning.events_behind " <>
          "WHERE event_planning.database_away()"
      )

    :ok
  end

  defp bring_database_back!, do: set_database_away!("RETURN true;")

  defp set_database_away!(body) do
    _created =
      Repo.query!("""
      CREATE OR REPLACE FUNCTION event_planning.database_away() RETURNS boolean
      LANGUAGE plpgsql AS $$
      BEGIN
        #{body}
      END
      $$
      """)

    :ok
  end

  defp took_place_long_ago! do
    event = publish!(@ended_long_ago)

    %{marked: 1} =
      MarkEventsTookPlace.run(EctoEventRepository, @took_place_long_ago, @batch_size)

    event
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
