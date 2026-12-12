defmodule Server.DomainEvents.FrozenEventRetriesTest do
  # Runs apart from the async tests (async: false), in shared sandbox mode,
  # so the process reads and writes through the test's own transaction, and
  # retries no other test's frozen Events.
  use Server.DataCase, async: false

  # Freezing logs a warning, which these tests do not check.
  @moduletag :capture_log

  import ExUnit.CaptureLog

  alias Server.DomainEvents.{
    Feed,
    FrozenEventRetries,
    FrozenEventRow,
    FrozenEvents,
    Outbox,
    ParkedStreamMessageRow,
    Position
  }

  alias Server.DomainEventsFixture.WireEvent
  alias Server.Test.LogForwarder

  @error "The domain event handler Bot.Notify failed on RosterChanged: it returned :error"
  @wait 2_000
  # An interval the tests never wait for: they send :run themselves.
  @never :timer.hours(1)

  describe "the retry job" do
    # It wakes the streams once it asked for a replay, so the test waits
    # for that rather than a fixed time.
    test "asks for the replay of a frozen Event's head once its retry is due, waking the streams" do
      consumer = "consumer_#{System.unique_integer([:positive])}"
      gathering_id = Ecto.UUID.generate()
      {:ok, frozen} = FrozenEvents.freeze(consumer, record!(gathering_id), gathering_id, @error)
      :ok = make_due!(frozen)
      :ok = Feed.subscribe()

      start_supervised!({FrozenEventRetries, interval: 10})

      assert_receive {Feed, :appended}, @wait
      assert Repo.get_by!(ParkedStreamMessageRow, consumer: consumer).status == "replaying"
    end

    # A failure the database will give again, such as a missing table, is
    # no reason to restart the process, which would fail the same way: it
    # waits for the next interval, logging each failure as an error. The
    # table is renamed in the test's transaction, which the process shares
    # and which rolls back with the test.
    test "logs an error when a run fails, and keeps running" do
      :ok = LogForwarder.forward_to_self()
      interval = 10

      expected_line =
        "the retry job of the frozen Events failed; it tries again in #{interval} ms:"

      _renamed =
        Repo.query!("ALTER TABLE domain_events.frozen_events RENAME TO frozen_events_gone")

      log =
        capture_log(fn ->
          retries = start_supervised!({FrozenEventRetries, interval: interval})
          assert_receive {:log, :error, ^expected_line <> _first_cause, ^retries}, @wait
          assert_receive {:log, :error, ^expected_line <> _second_cause, ^retries}, @wait
        end)

      refute log =~ "terminating"
    end
  end

  describe "the retry job, a failure that repeats" do
    # The job keeps what it logged between its runs, so a retry failing
    # the same way at every run, 5 seconds apart, is not logged in full
    # each time. Runs are driven by hand: the interval never passes.
    test "logs a frozen record's retry failing the same way at two runs in a row in full once" do
      consumer = "consumer_#{System.unique_integer([:positive])}"
      gathering_id = Ecto.UUID.generate()
      {:ok, frozen} = FrozenEvents.freeze(consumer, record!(gathering_id), gathering_id, @error)
      :ok = make_due!(frozen)
      :ok = fail_retries!(frozen)
      full_line = "the retry of the frozen record #{frozen.id} of Event #{gathering_id} for "
      retries = start_supervised!({FrozenEventRetries, interval: @never})

      log =
        capture_log(fn ->
          :ok = run!(retries)
          :ok = run!(retries)
        end)

      assert occurrences(log, full_line <> "consumer #{consumer} failed;") == 1
    end

    # A run failing as a whole (here a missing table, renamed and back in
    # the test's transaction) loses only its own updates of the throttle.
    test "keeps what it logged across a run that fails as a whole" do
      consumer = "consumer_#{System.unique_integer([:positive])}"
      gathering_id = Ecto.UUID.generate()
      {:ok, frozen} = FrozenEvents.freeze(consumer, record!(gathering_id), gathering_id, @error)
      :ok = make_due!(frozen)
      :ok = fail_retries!(frozen)
      full_line = "the retry of the frozen record #{frozen.id} of Event #{gathering_id} for "
      retries = start_supervised!({FrozenEventRetries, interval: @never})

      log =
        capture_log(fn ->
          :ok = run!(retries)
          _renamed = Repo.query!("ALTER TABLE domain_events.frozen_events RENAME TO gone")
          :ok = run!(retries)
          _renamed = Repo.query!("ALTER TABLE domain_events.gone RENAME TO frozen_events")
          :ok = run!(retries)
        end)

      assert log =~ "the retry job of the frozen Events failed"
      assert occurrences(log, full_line <> "consumer #{consumer} failed;") == 1
    end

    # The throttle lives in the process alone: once the supervisor
    # restarts it, or the server restarts, the next failure is logged in
    # full once more.
    test "logs the failure in full again from a new retry job process" do
      consumer = "consumer_#{System.unique_integer([:positive])}"
      gathering_id = Ecto.UUID.generate()
      {:ok, frozen} = FrozenEvents.freeze(consumer, record!(gathering_id), gathering_id, @error)
      :ok = make_due!(frozen)
      :ok = fail_retries!(frozen)
      full_line = "the retry of the frozen record #{frozen.id} of Event #{gathering_id} for "

      log =
        capture_log(fn ->
          :ok = run!(start_supervised!({FrozenEventRetries, interval: @never}))
          :ok = stop_supervised!(FrozenEventRetries)
          :ok = run!(start_supervised!({FrozenEventRetries, interval: @never}))
        end)

      assert occurrences(log, full_line <> "consumer #{consumer} failed;") == 2
    end
  end

  # Runs the retry job once, and waits for the run to end.
  defp run!(retries) do
    send(retries, :run)
    _state = :sys.get_state(retries)
    :ok
  end

  defp occurrences(log, line), do: length(String.split(log, line)) - 1

  # Makes each write of a retry of `frozen` fail, from a trigger created in
  # the test's transaction, which rolls back with it. Only the alert sets
  # alerted_at, so its write goes through.
  defp fail_retries!(%FrozenEventRow{id: id}) do
    _created =
      Repo.query!("""
      CREATE FUNCTION domain_events.fail_write() RETURNS trigger LANGUAGE plpgsql AS $$
      BEGIN
        RAISE EXCEPTION 'the write of the frozen record failed';
      END
      $$
      """)

    _created =
      Repo.query!(
        "CREATE TRIGGER fail_write BEFORE UPDATE ON domain_events.frozen_events " <>
          "FOR EACH ROW WHEN (OLD.id = #{id} AND " <>
          "NEW.alerted_at IS NOT DISTINCT FROM OLD.alerted_at) " <>
          "EXECUTE FUNCTION domain_events.fail_write()"
      )

    :ok
  end

  # Moves the frozen Event's next retry into the past.
  defp make_due!(frozen) do
    past = DateTime.add(DateTime.utc_now(), -1, :second)

    {1, _rows} =
      Repo.update_all(where(FrozenEventRow, id: ^frozen.id), set: [next_retry_at: past])

    :ok
  end

  defp record!(gathering_id) do
    event = WireEvent.new("RosterChanged", %{"event_id" => gathering_id})

    {:ok, [published]} =
      Repo.transact(fn -> {:ok, Outbox.append(Server.DomainEventsFixture.versioned([event]))} end)

    Position.of(published)
  end
end
