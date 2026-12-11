defmodule Server.EventPlanning.Infrastructure.TookPlaceSchedulerTest do
  # Runs apart from the async tests (async: false): the scheduler's process
  # reads and writes through the test's own transaction, in shared sandbox
  # mode, and the log handler that forwards lines is global.
  use Server.DataCase, async: false

  import ExUnit.CaptureLog
  import Server.SnowflakeFixture

  alias Server.EventPlanning.Application.DraftEvent
  alias Server.EventPlanning.Application.PublishEvent
  alias Server.EventPlanning.FailingEventRepository
  alias Server.EventPlanning.ForumChannelsStubs
  alias Server.EventPlanning.Infrastructure.EctoEventRepository
  alias Server.EventPlanning.Infrastructure.TookPlaceScheduler
  alias Server.Test.LogForwarder

  @now ~U[2026-12-06 12:00:00Z]
  @organizer_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"
  @batch_size 100
  @marked_event [:server, :event_planning, :took_place, :marked]
  # 18:00 in Paris, for 180 minutes: the events end at 19:00 UTC.
  @after_their_end ~U[2027-06-12 19:00:01Z]
  # The day after @now, so drafting takes it, long gone when a test runs.
  @ended_long_ago "2026-12-07T18:00"

  describe "mark/1" do
    test "emits a telemetry event with how many events it marked" do
      telemetry_ref = :telemetry_test.attach_event_handlers(self(), [@marked_event])
      on_exit(fn -> :telemetry.detach(telemetry_ref) end)
      _events = [publish!(), publish!()]

      _outcome = TookPlaceScheduler.mark(now: @after_their_end, batch_size: @batch_size)

      assert_received {@marked_event, ^telemetry_ref, %{count: 2}, _metadata}
    end

    test "logs at info how many events it marked, and at what instant" do
      previous_level = Logger.level()
      Logger.configure(level: :info)
      on_exit(fn -> Logger.configure(level: previous_level) end)
      _events = [publish!(), publish!()]

      expected_line =
        "[info] marked 2 scheduled events as took place, their end having passed at " <>
          DateTime.to_iso8601(@after_their_end)

      log =
        capture_log([level: :info], fn ->
          TookPlaceScheduler.mark(now: @after_their_end, batch_size: @batch_size)
        end)

      assert log =~ expected_line
    end

    # Postgres goes away after the first batch committed: the event marked
    # before the read that failed is stored, so it is logged and counted
    # all the same, beside the warning about the read.
    test "logs and counts the events a run marked before a read failed" do
      telemetry_ref = :telemetry_test.attach_event_handlers(self(), [@marked_event])
      on_exit(fn -> :telemetry.detach(telemetry_ref) end)
      previous_level = Logger.level()
      Logger.configure(level: :info)
      on_exit(fn -> Logger.configure(level: previous_level) end)
      batch_size = 1
      reads_before = 1
      read_failure = %DBConnection.ConnectionError{message: "the connection to Postgres was lost"}
      _events = [publish!(), publish!()]
      :ok = FailingEventRepository.fail_reading(reads_before, fn -> raise read_failure end)

      expected_line =
        "[info] marked 1 scheduled events as took place, their end having passed at " <>
          DateTime.to_iso8601(@after_their_end)

      log =
        capture_log([level: :info], fn ->
          TookPlaceScheduler.mark(
            now: @after_their_end,
            batch_size: batch_size,
            events: FailingEventRepository
          )
        end)

      assert_received {@marked_event, ^telemetry_ref, %{count: 1}, _metadata}
      assert log =~ expected_line
    end

    # The scheduler runs every minute: a line for every run that found
    # nothing to mark would bury the ones that say something.
    test "logs nothing at info when no event ended" do
      previous_level = Logger.level()
      Logger.configure(level: :info)
      on_exit(fn -> Logger.configure(level: previous_level) end)

      log =
        capture_log([level: :info], fn ->
          TookPlaceScheduler.mark(now: @after_their_end, batch_size: @batch_size)
        end)

      refute log =~ "as took place"
    end

    # The marking of one event fails, from a trigger created in the test's
    # transaction, which rolls back with the test: it is logged, as an
    # error, naming the event, and the others are marked all the same.
    test "logs an error naming each event it could not mark, and marks the others" do
      failing = publish!()
      _other = publish!()
      :ok = fail_marking!(failing.id.value, "raise_exception")

      expected_line =
        "[error] marking event #{failing.id.value} as took place failed; the next run " <>
          "tries it again:"

      log =
        capture_log(fn ->
          assert %{marked: 1} =
                   TookPlaceScheduler.mark(now: @after_their_end, batch_size: @batch_size)
        end)

      assert log =~ expected_line
    end

    # A stored event the domain no longer takes (a time zone dropped from
    # the time zone database, written here with SQL) is logged as an
    # error naming it, like an event whose marking failed, with what its
    # mapping raised, and the others are marked all the same.
    test "logs an error naming a stored event the domain no longer takes, and marks the others" do
      unreadable = publish!()
      _other = publish!()

      Repo.query!(
        "UPDATE event_planning.events SET time_zone = 'Mars/Olympus_Mons' WHERE id = $1",
        [Ecto.UUID.dump!(unreadable.id.value)]
      )

      expected_line =
        "[error] marking event #{unreadable.id.value} as took place failed; the next run " <>
          "tries it again: ** (Server.EventPlanning.Domain.DomainError) a time zone is an " <>
          "IANA time zone name"

      log =
        capture_log(fn ->
          assert %{marked: 1} =
                   TookPlaceScheduler.mark(now: @after_their_end, batch_size: @batch_size)
        end)

      assert log =~ expected_line
    end

    # Only a repository that reads past the run's instant, as this one
    # does, hands the run an event under way, which the domain refuses to
    # mark: the refusal is logged as an error naming the event, with its
    # reason, and no stacktrace, since nothing raised.
    test "logs an error naming an event the domain refused to mark, with the refusal's reason" do
      event = publish!()
      under_way = ~U[2027-06-12 18:59:59Z]
      :ok = FailingEventRepository.read_at(@after_their_end)

      expected_line =
        "[error] marking event #{event.id.value} as took place failed; the next run " <>
          "tries it again: the domain refused it, not_ended\n"

      log =
        capture_log(fn ->
          TookPlaceScheduler.mark(
            now: under_way,
            batch_size: @batch_size,
            events: FailingEventRepository
          )
        end)

      assert log =~ expected_line
    end

    # The ends are compared in UTC: the wall time of an instant in another
    # zone would move the cutoff by its offset.
    test "refuses a current instant outside UTC" do
      in_paris = DateTime.shift_zone!(@after_their_end, "Europe/Paris")

      assert_raise FunctionClauseError, fn ->
        TookPlaceScheduler.mark(now: in_paris, batch_size: @batch_size)
      end
    end

    # The database away for a moment (SQLSTATE 08006, as for a lost
    # connection) is routine: a warning, not an error.
    test "logs a warning naming the event when the database is away as it marks it" do
      failing = publish!()
      :ok = fail_marking!(failing.id.value, "connection_failure")

      expected_line =
        "[warning] marking event #{failing.id.value} as took place could not run, the " <>
          "database is away; the run stops there, and the next one tries again:"

      log =
        capture_log(fn ->
          TookPlaceScheduler.mark(now: @after_their_end, batch_size: @batch_size)
        end)

      assert log =~ expected_line
    end

    # The database goes away as the run marks its first event: every
    # event after it would fail the same way, each waiting out its own
    # checkout and logging its own warning, so the run stops there, with
    # one warning, and the next run tries them all again.
    test "stops a run at the first event it could not mark because the database is away, warning once" do
      failing = publish!("2027-06-12T17:00")
      left_scheduled = publish!()
      :ok = fail_marking!(failing.id.value, "connection_failure")
      expected_warnings = 1

      log =
        capture_log(fn ->
          TookPlaceScheduler.mark(now: @after_their_end, batch_size: @batch_size)
        end)

      warnings = Regex.scan(~r/\[warning\] marking .* could not run, the database is away/, log)
      assert {length(warnings), stored_status(left_scheduled)} == {expected_warnings, :scheduled}
    end

    # The connection pool goes away as the run marks its first event
    # (Postgres restarting, the repository's pool restarting with it):
    # DBConnection exits from the checkout rather than raising. That is the
    # database away, as routine as a lost connection: the run stops there,
    # with a warning naming the event, not an error.
    test "stops a run with a warning when the pool goes away as it marks an event" do
      failing = publish!("2027-06-12T17:00")
      left_scheduled = publish!()
      checkout_exit = {:noproc, {DBConnection.Holder, :checkout, [Server.Repo, []]}}
      :ok = FailingEventRepository.fail_marking(failing.id.value, fn -> exit(checkout_exit) end)

      expected_line =
        "[warning] marking event #{failing.id.value} as took place could not run, the " <>
          "database is away; the run stops there, and the next one tries again:"

      log =
        capture_log(fn ->
          TookPlaceScheduler.mark(
            now: @after_their_end,
            batch_size: @batch_size,
            events: FailingEventRepository
          )
        end)

      assert {log =~ expected_line, stored_status(left_scheduled)} == {true, :scheduled}
    end

    # A read that throws or exits, as a library under the repository
    # could, must not escape the run and crash the process, which would
    # restart it and its first run, to fail the same way: it is logged as
    # an error, like a read that raises, and the next run tries again.
    for {kind, failure} <- [
          {"throws", quote(do: fn -> throw(:the_read_threw) end)},
          {"exits", quote(do: fn -> exit(:the_read_exited) end)}
        ] do
      test "logs an error when a run's read #{kind}, rather than letting it escape" do
        reads_before = 0
        :ok = FailingEventRepository.fail_reading(reads_before, unquote(failure))

        expected_line = "[error] marking events as took place failed; the next run tries again:"

        log =
          capture_log(fn ->
            TookPlaceScheduler.mark(
              now: @after_their_end,
              batch_size: @batch_size,
              events: FailingEventRepository
            )
          end)

        assert log =~ expected_line
      end
    end
  end

  describe "the scheduler's process" do
    # The process marks at the current instant: an event drafted on
    # @now to start the next day has ended long before the test runs.
    test "marks once the first run is due, then again at every interval" do
      telemetry_ref = :telemetry_test.attach_event_handlers(self(), [@marked_event])
      on_exit(fn -> :telemetry.detach(telemetry_ref) end)
      wait = 2_000
      _first = publish!(@ended_long_ago)

      start_supervised!({TookPlaceScheduler, interval: 50, first_run: 0, batch_size: @batch_size})

      assert_receive {@marked_event, ^telemetry_ref, %{count: 1}, _metadata}, wait
      _second = publish!(@ended_long_ago)
      assert_receive {@marked_event, ^telemetry_ref, %{count: 1}, _metadata}, wait
    end

    # The run's read raises the error Postgres gives for a lost connection
    # (SQLSTATE 08006), as when the database is away: the events' table is
    # put behind a view that calls a function raising it, in the test's
    # transaction, which the process shares and which rolls back with the
    # test. Replacing the function brings the database back. The warning
    # is waited for, not a fixed time.
    test "logs a warning when the database is away, and marks at the next interval" do
      telemetry_ref = :telemetry_test.attach_event_handlers(self(), [@marked_event])
      on_exit(fn -> :telemetry.detach(telemetry_ref) end)
      :ok = LogForwarder.forward_to_self()
      wait = 2_000
      interval = 10

      expected_line =
        "marking events as took place could not run, the database is away; the next " <>
          "run tries again:"

      _event = publish!(@ended_long_ago)
      :ok = make_database_away!()

      capture_log(fn ->
        scheduler =
          start_supervised!(
            {TookPlaceScheduler, interval: interval, first_run: 0, batch_size: @batch_size}
          )

        assert_receive {:log, :warning, ^expected_line <> _cause, ^scheduler}, wait
        :ok = bring_database_back!()
        assert_receive {@marked_event, ^telemetry_ref, %{count: 1}, _metadata}, wait
      end)
    end

    # A failure the database will give again, such as a missing table or
    # grant, is no reason to restart the process, which would run again at
    # once and crash the same way: it waits for the next interval, logging
    # the failure each time, as an error. Here the events' table is renamed
    # in the test's transaction, which the process shares, and which rolls
    # back with the test. Two failures logged by the process first started
    # show it outlived the first.
    @tag :takes_a_table_away
    test "logs an error when a run fails otherwise, and keeps running" do
      :ok = LogForwarder.forward_to_self()
      wait = 2_000
      interval = 10
      expected_line = "marking events as took place failed; the next run tries again:"
      _renamed = Repo.query!("ALTER TABLE event_planning.events RENAME TO events_gone")

      log =
        capture_log(fn ->
          scheduler =
            start_supervised!(
              {TookPlaceScheduler, interval: interval, first_run: 0, batch_size: @batch_size}
            )

          assert_receive {:log, :error, ^expected_line <> _first_cause, ^scheduler}, wait
          assert_receive {:log, :error, ^expected_line <> _second_cause, ^scheduler}, wait
        end)

      refute log =~ "terminating"
    end
  end

  describe "configuration" do
    # An event is marked within a minute of its end, and soon after a
    # start, so one whose end passed while the server was down is marked
    # once it is back. The tests turn the process off and call mark/1
    # themselves, so a run of the application's own never marks their
    # events.
    test "runs every minute, first 10 seconds after the start, 100 events a read, and is off in the tests" do
      expected = [batch_size: 100, enabled: false, first_run: 10_000, interval: 60_000]

      options = Application.fetch_env!(:janus_server, TookPlaceScheduler)

      assert Enum.sort(options) == expected
    end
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

  defp stored_status(event) do
    {:ok, stored} = EctoEventRepository.fetch(event.id)
    stored.status
  end

  # Makes the update of the event with the ID raise the Postgres error
  # `error_code` (a condition name, such as connection_failure), from a
  # trigger created in the test's transaction, which rolls back with it.
  defp fail_marking!(event_id, error_code) do
    _created =
      Repo.query!("""
      CREATE FUNCTION event_planning.fail_marking() RETURNS trigger LANGUAGE plpgsql AS $$
      BEGIN
        RAISE EXCEPTION 'the update of the event failed' USING ERRCODE = '#{error_code}';
      END
      $$
      """)

    _created =
      Repo.query!(
        "CREATE TRIGGER fail_marking BEFORE UPDATE ON event_planning.events " <>
          "FOR EACH ROW WHEN (OLD.id = '#{event_id}') " <>
          "EXECUTE FUNCTION event_planning.fail_marking()"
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
end
