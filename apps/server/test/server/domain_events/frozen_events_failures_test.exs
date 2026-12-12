defmodule Server.DomainEvents.FrozenEventsFailuresTest do
  # Runs apart from the async tests (async: false): each test makes a
  # write fail from a trigger it creates in its transaction, which rolls
  # back with it, and that DDL would hold up every async test writing the
  # same table meanwhile.
  use Server.DataCase, async: false

  # Freezing and the failures log, which these tests do not check.
  @moduletag :capture_log

  import ExUnit.CaptureLog

  alias Server.DomainEvents.{
    FailureLogThrottle,
    FrozenEventRow,
    FrozenEvents,
    Outbox,
    ParkedStreamMessages,
    Position
  }

  alias Server.DomainEventsFixture.WireEvent

  @error "The domain event handler Bot.Notify failed on RosterChanged: it returned :error"
  @alert_after Application.compile_env!(:janus_server, [FrozenEvents, :alert_after])
  @log_interval Application.compile_env!(:janus_server, [
                  FrozenEvents,
                  :repeated_failure_log_interval
                ])
  # A trigger condition that fails the writes of a retry, at any time, and
  # lets the alert's write through: only the alert sets alerted_at.
  @retry_writes "NEW.alerted_at IS NOT DISTINCT FROM OLD.alerted_at"
  @janus_admin "janus_admin"
  @reason "the Event was cancelled by hand"

  describe "retry_due/2" do
    # The failure that is skipped is logged, naming the frozen record, its
    # Event and consumer, so a Janus admin can find out why it fails at
    # every run.
    test "logs an error naming the frozen record whose retry fails, its Event and consumer" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      {:ok, frozen} = FrozenEvents.freeze(consumer, record!(gathering_id), gathering_id, @error)
      :ok = fail_write!(frozen, "raise_exception", "true")

      expected_line =
        "[error] the retry of the frozen record #{frozen.id} of Event #{gathering_id} for " <>
          "consumer #{consumer} failed; the retry job goes on with the other frozen Events " <>
          "and tries it again at its next run: ** (Postgrex.Error) ERROR P0001 " <>
          "(raise_exception) the write of the frozen record failed"

      log = capture_log(fn -> _requested = FrozenEvents.retry_due(frozen.next_retry_at) end)

      assert log =~ expected_line
    end
  end

  describe "retry_due/3, a failure that repeats" do
    # A failure that repeats (a write a constraint refuses on a row edited
    # by hand) fails again at every run, 5 seconds apart: a full log each
    # time would bury the Janus admin's alert.
    test "logs nothing for the same failure of a frozen record's retry again within the interval" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      {:ok, frozen} = FrozenEvents.freeze(consumer, record!(gathering_id), gathering_id, @error)
      :ok = fail_write!(frozen, "raise_exception", "true")
      first_run_at = frozen.next_retry_at
      second_run_at = DateTime.add(first_run_at, 5, :second)
      named = "frozen record #{frozen.id}"

      {_requested, throttle} = FrozenEvents.retry_due(first_run_at, FailureLogThrottle.new(), [])
      log = capture_log(fn -> FrozenEvents.retry_due(second_run_at, throttle, []) end)

      refute log =~ named
    end

    # One short line per interval says the failure persists, for a
    # Janus admin filtering on errors, without burying the alert; the module
    # leads to the full log, which has the exception's message and the
    # stack trace.
    test "logs one short line without a stack trace once the same failure repeats for the interval" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      {:ok, frozen} = FrozenEvents.freeze(consumer, record!(gathering_id), gathering_id, @error)
      :ok = fail_write!(frozen, "raise_exception", @retry_writes)
      first_run_at = frozen.next_retry_at
      second_run_at = DateTime.add(first_run_at, 5, :second)
      third_run_at = DateTime.add(first_run_at, @log_interval, :millisecond)

      expected_line =
        "[error] the retry of the frozen record #{frozen.id} of Event #{gathering_id} for " <>
          "consumer #{consumer} still fails, with the same Postgrex.Error as logged in full at " <>
          "#{DateTime.to_iso8601(first_run_at)}: 2 failures since\n"

      {_requested, throttle} = FrozenEvents.retry_due(first_run_at, FailureLogThrottle.new(), [])
      {_requested, throttle} = FrozenEvents.retry_due(second_run_at, throttle, [])
      log = capture_log(fn -> FrozenEvents.retry_due(third_run_at, throttle, []) end)

      assert log =~ expected_line
      refute log =~ "the write of the frozen record failed"
      refute log =~ "(ecto_sql"
    end

    # The count runs from the full log, which has the message: a short
    # line in between does not restart it.
    test "counts the failures since the full log across the short lines" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      {:ok, frozen} = FrozenEvents.freeze(consumer, record!(gathering_id), gathering_id, @error)
      :ok = fail_write!(frozen, "raise_exception", @retry_writes)
      first_run_at = frozen.next_retry_at
      first_short_at = DateTime.add(first_run_at, @log_interval, :millisecond)
      quiet_run_at = DateTime.add(first_short_at, 5, :second)
      second_short_at = DateTime.add(first_short_at, @log_interval, :millisecond)

      expected_line =
        "still fails, with the same Postgrex.Error as logged in full at " <>
          "#{DateTime.to_iso8601(first_run_at)}: 3 failures since\n"

      {_requested, throttle} = FrozenEvents.retry_due(first_run_at, FailureLogThrottle.new(), [])
      {_requested, throttle} = FrozenEvents.retry_due(first_short_at, throttle, [])
      {_requested, throttle} = FrozenEvents.retry_due(quiet_run_at, throttle, [])
      log = capture_log(fn -> FrozenEvents.retry_due(second_short_at, throttle, []) end)

      assert log =~ expected_line
    end

    # Another error is another failure, which the reader needs in full,
    # and its own count starts from its full log.
    test "logs a different failure in full again and counts from it" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      {:ok, frozen} = FrozenEvents.freeze(consumer, record!(gathering_id), gathering_id, @error)
      :ok = fail_write!(frozen, "raise_exception", @retry_writes)
      first_run_at = frozen.next_retry_at
      second_run_at = DateTime.add(first_run_at, 5, :second)
      third_run_at = DateTime.add(second_run_at, @log_interval, :millisecond)

      expected_full_line =
        "[error] the retry of the frozen record #{frozen.id} of Event #{gathering_id} for " <>
          "consumer #{consumer} failed; the retry job goes on with the other frozen Events " <>
          "and tries it again at its next run: ** (Postgrex.Error) ERROR 23514 " <>
          "(check_violation) the frozen record breaks a check"

      expected_short_line =
        "as logged in full at #{DateTime.to_iso8601(second_run_at)}: 1 failure since\n"

      {_requested, throttle} = FrozenEvents.retry_due(first_run_at, FailureLogThrottle.new(), [])

      :ok =
        fail_writes_with!(
          "RAISE EXCEPTION 'the frozen record breaks a check' USING ERRCODE = 'check_violation'"
        )

      {{_requested, throttle}, full_log} =
        with_log(fn -> FrozenEvents.retry_due(second_run_at, throttle, []) end)

      short_log = capture_log(fn -> FrozenEvents.retry_due(third_run_at, throttle, []) end)

      assert full_log =~ expected_full_line
      assert short_log =~ expected_short_line
    end

    # A check or not-null violation's detail carries the failing row, whose
    # updated_at is the run's now: the same failure differs in its detail
    # at every run.
    test "logs nothing for a Postgres error again within the interval that differs only in its detail" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      {:ok, frozen} = FrozenEvents.freeze(consumer, record!(gathering_id), gathering_id, @error)
      :ok = fail_write!(frozen, "check_violation", @retry_writes)
      first_run_at = frozen.next_retry_at
      second_run_at = DateTime.add(first_run_at, 5, :second)
      named = "frozen record #{frozen.id}"

      :ok =
        fail_writes_with!(
          "RAISE EXCEPTION 'the frozen record breaks a check' USING ERRCODE = 'check_violation', " <>
            "DETAIL = 'Failing row contains (' || NEW.updated_at::text || ')'"
        )

      {_requested, throttle} = FrozenEvents.retry_due(first_run_at, FailureLogThrottle.new(), [])
      log = capture_log(fn -> FrozenEvents.retry_due(second_run_at, throttle, []) end)

      refute log =~ named
    end

    # The server's primary message is what tells one Postgres failure from
    # another of the same code.
    test "logs a Postgres error in full again when its primary message differs" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      {:ok, frozen} = FrozenEvents.freeze(consumer, record!(gathering_id), gathering_id, @error)
      :ok = fail_write!(frozen, "check_violation", @retry_writes)
      first_run_at = frozen.next_retry_at
      second_run_at = DateTime.add(first_run_at, 5, :second)

      expected_full_line =
        "[error] the retry of the frozen record #{frozen.id} of Event #{gathering_id} for " <>
          "consumer #{consumer} failed; the retry job goes on with the other frozen Events " <>
          "and tries it again at its next run: ** (Postgrex.Error) ERROR 23514 " <>
          "(check_violation) the frozen record breaks a check at "

      :ok =
        fail_writes_with!(
          "RAISE EXCEPTION 'the frozen record breaks a check at %', NEW.updated_at " <>
            "USING ERRCODE = 'check_violation'"
        )

      {_requested, throttle} = FrozenEvents.retry_due(first_run_at, FailureLogThrottle.new(), [])
      log = capture_log(fn -> FrozenEvents.retry_due(second_run_at, throttle, []) end)

      assert log =~ expected_full_line
    end

    # Once the retry went through, the failure is over: should one come
    # again (the replay failed, and the next retry fails), it is news.
    test "logs a failure in full again once a retry of the frozen record went through in between" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      position = record!(gathering_id)
      {:ok, frozen} = FrozenEvents.freeze(consumer, position, gathering_id, @error)
      :ok = fail_write!(frozen, "raise_exception", @retry_writes)
      failed_at = frozen.next_retry_at
      retried_at = DateTime.add(failed_at, 5, :second)
      replay_failed_at = DateTime.add(retried_at, 1, :second)
      first_replay = 1

      expected_line =
        "[error] the retry of the frozen record #{frozen.id} of Event #{gathering_id} for " <>
          "consumer #{consumer} failed;"

      {_requested, throttle} = FrozenEvents.retry_due(failed_at, FailureLogThrottle.new(), [])
      :ok = stop_failing_writes!()
      {1, throttle} = FrozenEvents.retry_due(retried_at, throttle, [])

      :ok =
        ParkedStreamMessages.report_replay(consumer, position, first_replay, {:failed, @error},
          now: replay_failed_at
        )

      :ok = fail_write!(frozen, "raise_exception", @retry_writes)
      next_retry_at = Repo.reload!(frozen).next_retry_at
      log = capture_log(fn -> FrozenEvents.retry_due(next_retry_at, throttle, []) end)

      assert log =~ expected_line
    end

    # The throttle stays bounded: an Event resumed, here by the Janus
    # admin's dismissal of its only held stream message, has nothing left
    # to fail.
    test "drops the failure of a frozen record that is no longer frozen" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      position = record!(gathering_id)
      {:ok, frozen} = FrozenEvents.freeze(consumer, position, gathering_id, @error)
      :ok = fail_write!(frozen, "raise_exception", @retry_writes)
      failed_at = frozen.next_retry_at
      next_run_at = DateTime.add(failed_at, 5, :second)

      {_requested, throttle} = FrozenEvents.retry_due(failed_at, FailureLogThrottle.new(), [])
      :ok = stop_failing_writes!()
      {:ok, _dismissed} = ParkedStreamMessages.dismiss(consumer, position, @janus_admin, @reason)
      {_requested, throttle_after} = FrozenEvents.retry_due(next_run_at, throttle, [])

      assert FailureLogThrottle.failing(throttle) == [{frozen.id, :retry}]
      assert FailureLogThrottle.failing(throttle_after) == []
    end

    # A frozen record whose next retry moved past the run (another server
    # node's retry went through and its replay failed, setting the next
    # retry later) is not retried, so it does not fail in that run.
    test "drops the failure of a frozen record that is no longer due" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      {:ok, frozen} = FrozenEvents.freeze(consumer, record!(gathering_id), gathering_id, @error)
      :ok = fail_write!(frozen, "raise_exception", @retry_writes)
      failed_at = frozen.next_retry_at
      next_run_at = DateTime.add(failed_at, 5, :second)
      later_retry_at = DateTime.add(next_run_at, 1, :minute)

      {_requested, throttle} = FrozenEvents.retry_due(failed_at, FailureLogThrottle.new(), [])
      :ok = stop_failing_writes!()

      {1, _rows} =
        Repo.update_all(from(row in FrozenEventRow, where: row.id == ^frozen.id),
          set: [next_retry_at: later_retry_at]
        )

      :ok = fail_write!(frozen, "raise_exception", @retry_writes)
      {_requested, throttle_after} = FrozenEvents.retry_due(next_run_at, throttle, [])

      assert FailureLogThrottle.failing(throttle) == [{frozen.id, :retry}]
      assert FailureLogThrottle.failing(throttle_after) == []
    end

    # The alert is the safety net of a failing retry: its failure is never
    # hidden behind the retry's, even with the same error.
    test "logs an alert's failure in full while the same failure of the retry is throttled" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      {:ok, frozen} = FrozenEvents.freeze(consumer, record!(gathering_id), gathering_id, @error)
      :ok = fail_write!(frozen, "raise_exception", "true")
      retry_failed_at = frozen.next_retry_at
      alert_at = DateTime.add(frozen.critical_failure_at, @alert_after, :millisecond)

      expected_line =
        "[error] the alert of the frozen record #{frozen.id} of Event #{gathering_id} for " <>
          "consumer #{consumer} failed;"

      {_requested, throttle} =
        FrozenEvents.retry_due(retry_failed_at, FailureLogThrottle.new(), [])

      log = capture_log(fn -> FrozenEvents.retry_due(alert_at, throttle, []) end)

      assert log =~ expected_line
    end

    # The other way round: a retry failing after the alert failed the same
    # way is news of its own.
    test "logs a retry's failure in full while the same failure of the alert is throttled" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      {:ok, frozen} = FrozenEvents.freeze(consumer, record!(gathering_id), gathering_id, @error)
      alert_failed_at = DateTime.add(frozen.critical_failure_at, @alert_after, :millisecond)
      retry_failed_at = DateTime.add(alert_failed_at, 5, :second)

      expected_line =
        "[error] the retry of the frozen record #{frozen.id} of Event #{gathering_id} for " <>
          "consumer #{consumer} failed;"

      {1, _rows} =
        Repo.update_all(from(row in FrozenEventRow, where: row.id == ^frozen.id),
          set: [next_retry_at: retry_failed_at]
        )

      :ok = fail_write!(frozen, "raise_exception", "true")

      {_requested, throttle} =
        FrozenEvents.retry_due(alert_failed_at, FailureLogThrottle.new(), [])

      log = capture_log(fn -> FrozenEvents.retry_due(retry_failed_at, throttle, []) end)

      assert FailureLogThrottle.failing(throttle) == [{frozen.id, :alert}]
      assert log =~ expected_line
    end

    test "logs the short line after the interval the config sets" do
      log_interval = :timer.minutes(1)
      :ok = put_setting(:repeated_failure_log_interval, log_interval)
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      {:ok, frozen} = FrozenEvents.freeze(consumer, record!(gathering_id), gathering_id, @error)
      :ok = fail_write!(frozen, "raise_exception", @retry_writes)
      first_run_at = frozen.next_retry_at
      second_run_at = DateTime.add(first_run_at, log_interval, :millisecond)

      expected_line =
        "[error] the retry of the frozen record #{frozen.id} of Event #{gathering_id} for " <>
          "consumer #{consumer} still fails"

      {_requested, throttle} = FrozenEvents.retry_due(first_run_at, FailureLogThrottle.new(), [])
      log = capture_log(fn -> FrozenEvents.retry_due(second_run_at, throttle, []) end)

      assert log =~ expected_line
    end
  end

  describe "retry_due/2, warning of a retry" do
    # Each retry commits on its own: its warning is logged once it did, so
    # the database away for a moment during a later Event's retry never
    # loses it. Here the first Event has no next retry and no replay in
    # flight, so its retry schedules one, with a warning.
    test "logs the warning of a retry it committed though a later retry of the same run fails" do
      consumer = unique_consumer()
      first_id = Ecto.UUID.generate()
      second_id = Ecto.UUID.generate()
      {:ok, first} = FrozenEvents.freeze(consumer, record!(first_id), first_id, @error)
      {:ok, second} = FrozenEvents.freeze(consumer, record!(second_id), second_id, @error)

      {1, _rows} =
        Repo.update_all(from(row in FrozenEventRow, where: row.id == ^first.id),
          set: [next_retry_at: nil]
        )

      :ok = fail_write!(second, "connection_failure", "true")

      expected_line =
        "[warning] Event #{first_id} of consumer #{consumer} is frozen with no retry " <>
          "scheduled and no replay in flight"

      log =
        capture_log(fn ->
          assert_raise Postgrex.Error, fn -> FrozenEvents.retry_due(second.next_retry_at) end
        end)

      assert log =~ expected_line
    end
  end

  describe "retry_due/2, alerting the Janus admin" do
    # Each alert commits on its own: one already committed is announced
    # before the next alert's transaction, so the database away for a
    # moment during it never loses the first, which no later run finds
    # due again.
    test "announces an alert it committed though a later alert of the same run fails" do
      telemetry_ref = attach_alerts()
      consumer = unique_consumer()
      first_id = Ecto.UUID.generate()
      second_id = Ecto.UUID.generate()
      {:ok, first} = FrozenEvents.freeze(consumer, record!(first_id), first_id, @error)
      {:ok, second} = FrozenEvents.freeze(consumer, record!(second_id), second_id, @error)
      alert_at = DateTime.add(second.critical_failure_at, @alert_after, :millisecond)
      :ok = fail_write!(second, "connection_failure", "NEW.alerted_at IS NOT NULL")

      assert_raise Postgrex.Error, fn -> FrozenEvents.retry_due(alert_at) end

      assert alerted_events(telemetry_ref, consumer) == [first.event_id]
    end

    # A frozen Event whose retry fails the same way at every run, such as
    # a write a constraint refuses on a row edited by hand: the alert is
    # the safety net for it, so the failure is logged and the run goes on
    # to alert.
    test "alerts though the retry of a frozen Event fails" do
      telemetry_ref = attach_alerts()
      consumer = unique_consumer()
      failing_id = Ecto.UUID.generate()
      other_id = Ecto.UUID.generate()
      {:ok, failing} = FrozenEvents.freeze(consumer, record!(failing_id), failing_id, @error)
      {:ok, other} = FrozenEvents.freeze(consumer, record!(other_id), other_id, @error)
      alert_at = DateTime.add(other.critical_failure_at, @alert_after, :millisecond)
      :ok = fail_write!(failing, "raise_exception", "NEW.alerted_at IS NULL")

      _requested = FrozenEvents.retry_due(alert_at)

      assert alerted_events(telemetry_ref, consumer) == [failing.event_id, other.event_id]
    end

    # An alert that fails the same way at every run never holds back the
    # alerts of the other frozen Events: it is logged, and the run goes on.
    test "alerts the other frozen Events though the alert of one fails" do
      telemetry_ref = attach_alerts()
      consumer = unique_consumer()
      failing_id = Ecto.UUID.generate()
      other_id = Ecto.UUID.generate()
      {:ok, failing} = FrozenEvents.freeze(consumer, record!(failing_id), failing_id, @error)
      {:ok, other} = FrozenEvents.freeze(consumer, record!(other_id), other_id, @error)
      alert_at = DateTime.add(other.critical_failure_at, @alert_after, :millisecond)
      :ok = fail_write!(failing, "raise_exception", "NEW.alerted_at IS NOT NULL")

      _requested = FrozenEvents.retry_due(alert_at)

      assert alerted_events(telemetry_ref, consumer) == [other.event_id]
    end
  end

  describe "retry_due/2, announcing an alert" do
    # A setting the announcement reads that is no duration (max_retry_delay
    # written as text in the config) makes it raise once the alert
    # committed: no later run finds that Event due again, so the log says
    # the alert was recorded but not announced, rather than that it is
    # tried again.
    test "logs that the alert of the frozen Event committed but its announcement failed" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      {:ok, frozen} = FrozenEvents.freeze(consumer, record!(gathering_id), gathering_id, @error)
      alert_at = DateTime.add(frozen.critical_failure_at, @alert_after, :millisecond)
      :ok = put_setting(:max_retry_delay, "10 minutes")

      expected_line =
        "[error] the Janus admin's alert of Event #{gathering_id}, frozen for consumer " <>
          "#{consumer}, committed, but its announcement failed, and no later run announces " <>
          ~s|it; list the frozen Events with bin/server eval | <>
          ~s|'Server.Release.frozen_events("#{consumer}")': ** (ArithmeticError)|

      log = capture_log(fn -> _requested = FrozenEvents.retry_due(alert_at) end)

      assert log =~ expected_line
    end
  end

  # Sets the FrozenEvents setting `key` to `value` for the rest of the
  # test, which runs apart from the async tests.
  defp put_setting(key, value) do
    settings = Application.get_env(:janus_server, FrozenEvents, [])
    on_exit(fn -> Application.put_env(:janus_server, FrozenEvents, settings) end)
    Application.put_env(:janus_server, FrozenEvents, Keyword.put(settings, key, value))
  end

  # Makes each update of `frozen` that meets `condition` (SQL on OLD and
  # NEW) raise the Postgres error `error_code` (a condition name, such as
  # connection_failure), from a trigger created in the test's transaction,
  # which rolls back with it.
  defp fail_write!(%FrozenEventRow{id: id}, error_code, condition) do
    :ok =
      fail_writes_with!(
        "RAISE EXCEPTION 'the write of the frozen record failed' USING ERRCODE = '#{error_code}'"
      )

    _created =
      Repo.query!(
        "CREATE TRIGGER fail_write BEFORE UPDATE ON domain_events.frozen_events " <>
          "FOR EACH ROW WHEN (OLD.id = #{id} AND #{condition}) " <>
          "EXECUTE FUNCTION domain_events.fail_write()"
      )

    :ok
  end

  # Drops the trigger of fail_write!/3: the writes go through again.
  defp stop_failing_writes! do
    _dropped = Repo.query!("DROP TRIGGER fail_write ON domain_events.frozen_events")
    :ok
  end

  # Makes the trigger of fail_write!/3 fail with the PL/pgSQL `raise`
  # statement from here on, which may read OLD and NEW.
  defp fail_writes_with!(raise) do
    _replaced =
      Repo.query!("""
      CREATE OR REPLACE FUNCTION domain_events.fail_write() RETURNS trigger LANGUAGE plpgsql AS $$
      BEGIN
        #{raise};
      END
      $$
      """)

    :ok
  end

  # The IDs of the Events alerted for `consumer` so far, in the order they
  # were alerted.
  defp alerted_events(telemetry_ref, consumer) do
    Enum.map(alerts(telemetry_ref, consumer), fn {_measurements, metadata} ->
      metadata.event_id
    end)
  end

  # Collects the alert telemetry events from here on, for alerts/2.
  defp attach_alerts do
    alert_event = [:server, :domain_events, :frozen_event, :alert]
    telemetry_ref = :telemetry_test.attach_event_handlers(self(), [alert_event])
    on_exit(fn -> :telemetry.detach(telemetry_ref) end)
    telemetry_ref
  end

  # The alerts received for `consumer` so far, each its measurements and
  # metadata, in the order they came.
  defp alerts(telemetry_ref, consumer, received \\ []) do
    receive do
      {[:server, :domain_events, :frozen_event, :alert], ^telemetry_ref, measurements,
       %{consumer: ^consumer} = metadata} ->
        alerts(telemetry_ref, consumer, [{measurements, metadata} | received])
    after
      0 -> Enum.reverse(received)
    end
  end

  defp record!(gathering_id) do
    event = WireEvent.new("RosterChanged", %{"event_id" => gathering_id})

    {:ok, [published]} =
      Repo.transact(fn -> {:ok, Outbox.append(Server.DomainEventsFixture.versioned([event]))} end)

    Position.of(published)
  end

  defp unique_consumer, do: "consumer_#{System.unique_integer([:positive])}"
end
