defmodule Server.DomainEvents.RetentionTest do
  # Runs apart from the async tests (async: false): a run deletes every outbox
  # row it sees, and the tests that commit their domain events outside the SQL
  # sandbox must not lose theirs to it.
  use Server.DataCase, async: false

  import ExUnit.CaptureLog

  alias Server.DomainEvents

  alias Server.DomainEvents.{
    ConsumerPositions,
    Feed,
    FrozenEvents,
    OneTimeEffects,
    ParkedStreamMessages,
    Position,
    Retention,
    StreamCrashes
  }

  alias Server.DomainEventsFixture, as: Fixture
  alias Server.Test.LogForwarder

  @window :timer.hours(24 * 30)
  @batch_size 100
  @crash_error "** (RuntimeError) the stream could not get past it"

  describe "prune/1" do
    # A consumer without a checkpoint reads from the start of what is
    # retained, as any new consumer does; the outbox's last row stays, so
    # a position the stream handed out is never past its end.
    test "deletes the rows older than the window, but the outbox's last one, when no consumer saved a checkpoint" do
      [_first, _second, last] =
        record_notes!(["Bring the tent", "Bring the stove", "Bring the map"])

      past_the_window = DateTime.add(DateTime.utc_now(), @window + :timer.hours(1), :millisecond)

      deleted = Retention.prune(window: @window, batch_size: @batch_size, now: past_the_window)

      assert {deleted, remaining_sequences()} == {2, [last.sequence]}
    end

    # Deleting past a checkpoint would lose domain events its consumer has not
    # read, however old it is. The row at the checkpoint stays too. The
    # checkpoints hold back old rows, so the run warns.
    @tag :capture_log
    test "keeps the rows at and past the lowest checkpoint, however old" do
      [_first, second, third, last] =
        record_notes!(["Bring the tent", "Bring the stove", "Bring the map", "Bring the rope"])

      :ok = ConsumerPositions.save(unique_consumer(), Position.of(third))
      :ok = ConsumerPositions.save(unique_consumer(), Position.of(second))
      past_the_window = DateTime.add(DateTime.utc_now(), @window + :timer.hours(1), :millisecond)

      deleted = Retention.prune(window: @window, batch_size: @batch_size, now: past_the_window)

      assert {deleted, remaining_sequences()} ==
               {1, [second.sequence, third.sequence, last.sequence]}
    end

    # A parked stream message is handed on again only by a replay, out of
    # the stream's order, which needs its outbox row however far its
    # consumer's checkpoint has moved past it.
    @tag :capture_log
    test "keeps the rows at and past the lowest open parked stream message, however old" do
      consumer = unique_consumer()

      [_first, parked, third, last] =
        record_notes!(["Bring the tent", "Bring the stove", "Bring the map", "Bring the rope"])

      _parked = ParkedStreamMessages.park(consumer, Position.of(parked), @crash_error, 3)
      :ok = ConsumerPositions.save(consumer, Position.of(last))
      past_the_window = DateTime.add(DateTime.utc_now(), @window + :timer.hours(1), :millisecond)

      deleted = Retention.prune(window: @window, batch_size: @batch_size, now: past_the_window)

      assert {deleted, remaining_sequences()} ==
               {1, [parked.sequence, third.sequence, last.sequence]}
    end

    # A stream message held back for a frozen Event is an open parked
    # stream message: its replay, as the Event resumes, needs its row.
    @tag :capture_log
    test "keeps the rows at and past the lowest held stream message of a frozen Event, however old" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      error = "The domain event handler Bot.Notify failed: it returned :error"

      [_first, held, third, last] =
        record_notes!(["Bring the tent", "Bring the stove", "Bring the map", "Bring the rope"])

      :ok = about_event!(held, gathering_id)
      {:ok, _frozen} = FrozenEvents.freeze(consumer, Position.of(held), gathering_id, error)
      :ok = ConsumerPositions.save(consumer, Position.of(last))
      past_the_window = DateTime.add(DateTime.utc_now(), @window + :timer.hours(1), :millisecond)

      deleted = Retention.prune(window: @window, batch_size: @batch_size, now: past_the_window)

      assert {deleted, remaining_sequences()} ==
               {1, [held.sequence, third.sequence, last.sequence]}
    end

    # A consumer claims a one-time effect of a domain event only while it
    # can be handed that domain event, so only while its row is in the
    # outbox: its record goes with the row, never before it.
    test "deletes the record of a one-time effect with its domain event's row, keeping one whose row stays" do
      consumer = unique_consumer()
      [gone_event_id, kept_event_id] = [Ecto.UUID.generate(), Ecto.UUID.generate()]

      [first, _second, last] =
        record_notes!(["Bring the tent", "Bring the stove", "Bring the map"])

      :ok = about_event!(first, gone_event_id)
      :ok = about_event!(last, kept_event_id)
      :ok = completed_effect!(consumer, gone_event_id)
      :ok = completed_effect!(consumer, kept_event_id)
      past_the_window = DateTime.add(DateTime.utc_now(), @window + :timer.hours(1), :millisecond)

      _deleted = Retention.prune(window: @window, batch_size: @batch_size, now: past_the_window)

      assert remaining_effect_event_ids(consumer) == [kept_event_id]
    end

    # A server older than the archiving job runs the consumer that archived
    # at once until its container stops, so during a rolling deploy it
    # writes its checkpoint, a crash record or a parked stream message back
    # after the migration. No server reads them any more: left there, its
    # checkpoint would hold back every row from it on for good.
    @tag :capture_log
    test "deletes the records of a retired consumer before it bounds the run, so they hold back nothing" do
      retired_consumer = "server:archive_when_took_place"

      [first, parked, crashed, last] =
        record_notes!(["Bring the tent", "Bring the stove", "Bring the map", "Bring the rope"])

      :ok = ConsumerPositions.save(retired_consumer, Position.of(first))
      _parked = ParkedStreamMessages.park(retired_consumer, Position.of(parked), @crash_error, 3)
      {:ok, _report} = StreamCrashes.report(retired_consumer, Position.of(crashed), @crash_error)
      past_the_window = DateTime.add(DateTime.utc_now(), @window + :timer.hours(1), :millisecond)

      deleted = Retention.prune(window: @window, batch_size: @batch_size, now: past_the_window)

      assert {deleted, remaining_sequences(), records_of(retired_consumer)} ==
               {3, [last.sequence], %{checkpoints: 0, crash_records: 0, parked: 0}}
    end

    # Dismissing deletes nothing: the row goes by normal retention.
    @tag :capture_log
    test "deletes the row of a parked stream message once it is dismissed" do
      consumer = unique_consumer()

      [_first, parked, _third, last] =
        record_notes!(["Bring the tent", "Bring the stove", "Bring the map", "Bring the rope"])

      _parked = ParkedStreamMessages.park(consumer, Position.of(parked), @crash_error, 3)
      :ok = ConsumerPositions.save(consumer, Position.of(last))

      {:ok, _dismissed} =
        ParkedStreamMessages.dismiss(consumer, Position.of(parked), "ada", "fixed")

      past_the_window = DateTime.add(DateTime.utc_now(), @window + :timer.hours(1), :millisecond)

      deleted = Retention.prune(window: @window, batch_size: @batch_size, now: past_the_window)

      assert {deleted, remaining_sequences()} == {3, [last.sequence]}
    end

    # An open parked stream message nobody acts on would keep every row
    # from it on for good, silently.
    test "warns, naming the parked stream message and how to act on it, when it holds back rows past the window" do
      consumer = unique_consumer()

      [_first, parked, _third, last] =
        record_notes!(["Bring the tent", "Bring the stove", "Bring the map", "Bring the rope"])

      token = Position.to_string(Position.of(parked))

      {record, _notices} =
        ParkedStreamMessages.park(consumer, Position.of(parked), @crash_error, 3)

      :ok = ConsumerPositions.save(consumer, Position.of(last))
      past_the_window = DateTime.add(DateTime.utc_now(), @window + :timer.hours(1), :millisecond)
      cutoff = DateTime.add(past_the_window, -@window, :millisecond)

      expected_line =
        "[warning] outbox retention keeps rows recorded before #{DateTime.to_iso8601(cutoff)} " <>
          "from the parked stream message at position #{token} of consumer #{consumer} on: " <>
          "it is open since #{DateTime.to_iso8601(record.parked_at)}. Replay or dismiss it " <>
          "with bin/server eval " <>
          ~s|'Server.Release.replay_parked_stream_message("#{consumer}", "#{token}", | <>
          ~s|"<Janus admin>")' or bin/server eval | <>
          ~s|'Server.Release.dismiss_parked_stream_message("#{consumer}", "#{token}", | <>
          ~s|"<Janus admin>", "<reason>")'|

      log =
        capture_log(fn ->
          Retention.prune(window: @window, batch_size: @batch_size, now: past_the_window)
        end)

      assert log =~ expected_line
    end

    @tag :capture_log
    test "emits a telemetry event naming the consumer and the position when an open parked stream message holds back rows past the window" do
      parked_held_back_event = [:server, :domain_events, :retention, :parked_held_back]
      telemetry_ref = :telemetry_test.attach_event_handlers(self(), [parked_held_back_event])
      on_exit(fn -> :telemetry.detach(telemetry_ref) end)
      consumer = unique_consumer()

      [_first, parked, _third, last] =
        record_notes!(["Bring the tent", "Bring the stove", "Bring the map", "Bring the rope"])

      _parked = ParkedStreamMessages.park(consumer, Position.of(parked), @crash_error, 3)
      :ok = ConsumerPositions.save(consumer, Position.of(last))
      expected_metadata = %{consumer: consumer, position: Position.to_string(Position.of(parked))}
      past_the_window = DateTime.add(DateTime.utc_now(), @window + :timer.hours(1), :millisecond)

      _deleted = Retention.prune(window: @window, batch_size: @batch_size, now: past_the_window)

      assert_received {^parked_held_back_event, ^telemetry_ref, %{count: 1}, ^expected_metadata}
    end

    # A large backlog is deleted a batch at a time, each its own statement,
    # so no one statement holds the outbox for long.
    test "deletes batch after batch until a batch deletes fewer rows than the batch size" do
      batch_size = 1

      [_first, _second, _third, last] =
        record_notes!(["Bring the tent", "Bring the stove", "Bring the map", "Bring the rope"])

      past_the_window = DateTime.add(DateTime.utc_now(), @window + :timer.hours(1), :millisecond)

      deleted = Retention.prune(window: @window, batch_size: batch_size, now: past_the_window)

      assert {deleted, remaining_sequences()} == {3, [last.sequence]}
    end

    test "keeps the rows newer than the window" do
      [first, second, last] =
        record_notes!(["Bring the tent", "Bring the stove", "Bring the map"])

      now = DateTime.utc_now()
      backdate!(first, DateTime.add(now, -@window - :timer.hours(1), :millisecond))

      deleted = Retention.prune(window: @window, batch_size: @batch_size, now: now)

      assert {deleted, remaining_sequences()} == {1, [second.sequence, last.sequence]}
    end

    test "emits a telemetry event with how many rows it deleted" do
      deleted_event = [:server, :domain_events, :retention, :deleted]
      telemetry_ref = :telemetry_test.attach_event_handlers(self(), [deleted_event])
      on_exit(fn -> :telemetry.detach(telemetry_ref) end)
      _published = record_notes!(["Bring the tent", "Bring the stove", "Bring the map"])
      past_the_window = DateTime.add(DateTime.utc_now(), @window + :timer.hours(1), :millisecond)

      _deleted = Retention.prune(window: @window, batch_size: @batch_size, now: past_the_window)

      assert_received {^deleted_event, ^telemetry_ref, %{count: 2}, _metadata}
    end

    test "logs at info how many rows it deleted, and up to when" do
      previous_level = Logger.level()
      Logger.configure(level: :info)
      on_exit(fn -> Logger.configure(level: previous_level) end)
      _published = record_notes!(["Bring the tent", "Bring the stove", "Bring the map"])
      past_the_window = DateTime.add(DateTime.utc_now(), @window + :timer.hours(1), :millisecond)
      cutoff = DateTime.add(past_the_window, -@window, :millisecond)

      expected_line =
        "[info] outbox retention deleted 2 rows recorded before #{DateTime.to_iso8601(cutoff)}"

      log =
        capture_log([level: :info], fn ->
          Retention.prune(window: @window, batch_size: @batch_size, now: past_the_window)
        end)

      assert log =~ expected_line
    end

    # A consumer that is gone keeps its checkpoint, and with it every row
    # past it, for good: the Janus admin must hear about it.
    test "warns, naming the consumer, its position and when it saved it, when a checkpoint holds back rows past the window" do
      consumer = unique_consumer()

      [first, _second, _last] =
        record_notes!(["Bring the tent", "Bring the stove", "Bring the map"])

      :ok = ConsumerPositions.save(consumer, Position.of(first))
      saved_at = saved_at(consumer)
      past_the_window = DateTime.add(DateTime.utc_now(), @window + :timer.hours(1), :millisecond)
      cutoff = DateTime.add(past_the_window, -@window, :millisecond)

      expected_line =
        "[warning] outbox retention keeps rows recorded before #{DateTime.to_iso8601(cutoff)} " <>
          "that consumer #{consumer} has not read: its checkpoint, position " <>
          "#{Position.to_string(Position.of(first))}, was last saved at " <>
          "#{DateTime.to_iso8601(saved_at)}. If that consumer is gone for good, clear its " <>
          "checkpoint with bin/server eval " <>
          ~s|'Server.Release.reset_consumer_positions("#{consumer}")'|

      log =
        capture_log(fn ->
          Retention.prune(window: @window, batch_size: @batch_size, now: past_the_window)
        end)

      assert log =~ expected_line
    end

    @tag :capture_log
    test "emits a telemetry event naming the consumer and its position when a checkpoint holds back rows past the window" do
      held_back_event = [:server, :domain_events, :retention, :held_back]
      telemetry_ref = :telemetry_test.attach_event_handlers(self(), [held_back_event])
      on_exit(fn -> :telemetry.detach(telemetry_ref) end)
      consumer = unique_consumer()

      [first, _second, _last] =
        record_notes!(["Bring the tent", "Bring the stove", "Bring the map"])

      :ok = ConsumerPositions.save(consumer, Position.of(first))
      expected_metadata = %{consumer: consumer, position: Position.to_string(Position.of(first))}
      past_the_window = DateTime.add(DateTime.utc_now(), @window + :timer.hours(1), :millisecond)

      _deleted = Retention.prune(window: @window, batch_size: @batch_size, now: past_the_window)

      assert_received {^held_back_event, ^telemetry_ref, %{count: 1}, ^expected_metadata}
    end
  end

  describe "prune/1 across transactions" do
    # The rows a test records otherwise share its sandbox transaction: these
    # set each row's transaction ID, so the reading order and the sequence
    # order differ. A row of a lower transaction comes first, whatever its
    # sequence: here the row deleted has a higher sequence than the
    # checkpoint, and the rows kept below it in sequence are past it.
    @tag :capture_log
    test "deletes the rows of the transactions before the checkpoint's, whatever their sequence" do
      empty_outbox!()
      checkpoint = insert_row!(200)
      _before_checkpoint = insert_row!(100)
      past_checkpoint = insert_row!(200)
      last = insert_row!(300)
      :ok = ConsumerPositions.save(unique_consumer(), checkpoint)
      past_the_window = DateTime.add(DateTime.utc_now(), @window + :timer.hours(1), :millisecond)

      deleted = Retention.prune(window: @window, batch_size: @batch_size, now: past_the_window)

      assert {deleted, remaining_sequences()} ==
               {1, [checkpoint.sequence, past_checkpoint.sequence, last.sequence]}
    end

    # Rows folded after a restore, or recorded before transaction IDs were
    # stored, sit in transaction 0, before every row of a later one.
    @tag :capture_log
    test "deletes the rows of transaction 0 before a checkpoint in a later transaction" do
      empty_outbox!()
      checkpoint = insert_row!(500)
      _first_legacy = insert_row!(0)
      _second_legacy = insert_row!(0)
      last = insert_row!(600)
      :ok = ConsumerPositions.save(unique_consumer(), checkpoint)
      past_the_window = DateTime.add(DateTime.utc_now(), @window + :timer.hours(1), :millisecond)

      deleted = Retention.prune(window: @window, batch_size: @batch_size, now: past_the_window)

      assert {deleted, remaining_sequences()} == {2, [checkpoint.sequence, last.sequence]}
    end

    # A checkpoint handed out after a fold, or a legacy bare position, is in
    # transaction 0: only the rows of transaction 0 before it go, and every
    # row of a later transaction stays, a lower sequence included.
    @tag :capture_log
    test "deletes only the rows of transaction 0 before a checkpoint in transaction 0" do
      empty_outbox!()
      later_transaction = insert_row!(700)
      _before_checkpoint = insert_row!(0)
      checkpoint = insert_row!(0)
      last = insert_row!(700)
      :ok = ConsumerPositions.save(unique_consumer(), checkpoint)
      past_the_window = DateTime.add(DateTime.utc_now(), @window + :timer.hours(1), :millisecond)

      deleted = Retention.prune(window: @window, batch_size: @batch_size, now: past_the_window)

      assert {deleted, remaining_sequences()} ==
               {1, [later_transaction.sequence, checkpoint.sequence, last.sequence]}
    end

    # With no row there is no last row to bound the run: it deletes
    # nothing, whatever the checkpoints hold.
    test "deletes nothing from an empty outbox, a checkpoint saved or not" do
      empty_outbox!()

      :ok =
        ConsumerPositions.save(unique_consumer(), %Position{transaction_id: 742, sequence: 18})

      past_the_window = DateTime.add(DateTime.utc_now(), @window + :timer.hours(1), :millisecond)

      deleted = Retention.prune(window: @window, batch_size: @batch_size, now: past_the_window)

      assert {deleted, remaining_sequences()} == {0, []}
    end
  end

  describe "prune/1 and the readers of the outbox" do
    # What retention deletes is below every checkpoint, so a consumer that
    # resumes from its checkpoint reads what it would have read anyway.
    @tag :capture_log
    test "leaves a consumer that resumes from its checkpoint the same domain events to read" do
      limit = 100

      [_first, second, _third, _last] =
        record_notes!(["Bring the tent", "Bring the stove", "Bring the map", "Bring the rope"])

      checkpoint = Position.of(second)
      :ok = ConsumerPositions.save(unique_consumer(), checkpoint)
      before_prune = Feed.list_after(checkpoint, limit)
      past_the_window = DateTime.add(DateTime.utc_now(), @window + :timer.hours(1), :millisecond)

      _deleted = Retention.prune(window: @window, batch_size: @batch_size, now: past_the_window)

      assert Feed.list_after(checkpoint, limit) == before_prune
    end

    # A consumer at the outbox's last row has read everything: its
    # checkpoint keeps the last row, which stays anyway, and nothing else.
    test "says nothing of a consumer whose checkpoint is the outbox's last row" do
      [_first, _second, last] =
        record_notes!(["Bring the tent", "Bring the stove", "Bring the map"])

      :ok = ConsumerPositions.save(unique_consumer(), Position.of(last))
      past_the_window = DateTime.add(DateTime.utc_now(), @window + :timer.hours(1), :millisecond)

      log =
        capture_log(fn ->
          Retention.prune(window: @window, batch_size: @batch_size, now: past_the_window)
        end)

      refute log =~ "outbox retention keeps rows"
    end
  end

  describe "the retention process" do
    # The tests run in shared sandbox mode (async: false), so the process
    # reads and deletes through the test's own transaction. A window of 0
    # makes every row recorded before the run old enough.
    test "prunes once the first run is due, then again at every interval" do
      deleted_event = [:server, :domain_events, :retention, :deleted]
      telemetry_ref = :telemetry_test.attach_event_handlers(self(), [deleted_event])
      on_exit(fn -> :telemetry.detach(telemetry_ref) end)
      wait = 2_000
      notebook = Fixture.create_notebook!()
      _published = record_notes!(["Bring the tent", "Bring the stove"])

      start_supervised!(
        {Retention, window: 0, interval: 50, first_run: 0, batch_size: @batch_size}
      )

      assert_receive {^deleted_event, ^telemetry_ref, %{count: 1}, _metadata}, wait

      {:ok, _note_ids, _published} =
        DomainEvents.transact(Fixture.write_notes(notebook, ["Bring the map"]))

      assert_receive {^deleted_event, ^telemetry_ref, %{count: 1}, _metadata}, wait
    end

    # The run's delete raises the error Postgres gives for a lost
    # connection (SQLSTATE 08006), as when the database is away, from a
    # trigger created in the test's transaction, which the process shares
    # and which rolls back with the test. Dropping the trigger brings the
    # database back. The warning is waited for, not a fixed time.
    test "logs a warning when the database is away, and prunes at the next interval" do
      deleted_event = [:server, :domain_events, :retention, :deleted]
      telemetry_ref = :telemetry_test.attach_event_handlers(self(), [deleted_event])
      on_exit(fn -> :telemetry.detach(telemetry_ref) end)
      :ok = LogForwarder.forward_to_self()
      wait = 2_000
      interval = 10

      expected_line =
        "outbox retention could not run, the database is away; it tries again in " <>
          "#{interval} ms:"

      _published = record_notes!(["Bring the tent", "Bring the stove"])
      :ok = make_database_away!()

      capture_log(fn ->
        retention =
          start_supervised!(
            {Retention, window: 0, interval: interval, first_run: 0, batch_size: @batch_size}
          )

        assert_receive {:log, :warning, ^expected_line <> _cause, ^retention}, wait
        :ok = bring_database_back!()
        assert_receive {^deleted_event, ^telemetry_ref, %{count: 1}, _metadata}, wait
      end)
    end

    # A failure the database will give again, such as a missing table or
    # grant, is no reason to restart the process, which would run again at
    # once and crash the same way: it waits for the next interval, logging
    # the failure each time, as an error. Here the checkpoints' table is
    # renamed in the test's transaction, which the process shares, and
    # which rolls back with the test. Two failures logged by the process
    # first started show it outlived the first.
    test "logs an error when a run fails otherwise, and keeps running" do
      :ok = LogForwarder.forward_to_self()
      wait = 2_000
      interval = 10
      expected_line = "outbox retention failed; it tries again in #{interval} ms:"

      _renamed =
        Repo.query!(
          "ALTER TABLE domain_events.consumer_positions RENAME TO consumer_positions_gone"
        )

      log =
        capture_log(fn ->
          retention =
            start_supervised!(
              {Retention, window: 0, interval: interval, first_run: 0, batch_size: @batch_size}
            )

          assert_receive {:log, :error, ^expected_line <> _first_cause, ^retention}, wait
          assert_receive {:log, :error, ^expected_line <> _second_cause, ^retention}, wait
        end)

      refute log =~ "terminating"
    end
  end

  defp make_database_away! do
    _created =
      Repo.query!("""
      CREATE FUNCTION domain_events.database_away() RETURNS trigger LANGUAGE plpgsql AS $$
      BEGIN
        RAISE EXCEPTION 'the connection to the database was lost'
          USING ERRCODE = 'connection_failure';
      END
      $$
      """)

    _created =
      Repo.query!(
        "CREATE TRIGGER database_away BEFORE DELETE ON domain_events.outbox " <>
          "FOR EACH STATEMENT EXECUTE FUNCTION domain_events.database_away()"
      )

    :ok
  end

  defp bring_database_back! do
    _dropped = Repo.query!("DROP TRIGGER database_away ON domain_events.outbox")
    :ok
  end

  defp saved_at(consumer) do
    %{rows: [[saved_at]]} =
      Repo.query!(
        "SELECT updated_at FROM domain_events.consumer_positions WHERE consumer = $1",
        [consumer]
      )

    saved_at
  end

  defp unique_consumer, do: "consumer_#{System.unique_integer([:positive])}"

  # Records one domain event per body on an outbox that holds no other row (the
  # delete is rolled back with the test), and returns them as published.
  defp record_notes!(bodies) do
    _deleted = Repo.query!("DELETE FROM domain_events.outbox")
    notebook = Fixture.create_notebook!()
    {:ok, _note_ids, published} = DomainEvents.transact(Fixture.write_notes(notebook, bodies))
    published
  end

  # Makes the row of `published` a domain event about the Event
  # `gathering_id`, as a frozen Event's held stream message is.
  defp about_event!(published, gathering_id) do
    %{num_rows: 1} =
      Repo.query!(
        "UPDATE domain_events.outbox " <>
          "SET payload = payload || jsonb_build_object('event_id', $3::text), event_version = 1 " <>
          "WHERE transaction_id = $1::xid8 AND sequence = $2",
        [published.transaction_id, published.sequence, gathering_id]
      )

    :ok
  end

  defp empty_outbox! do
    _deleted = Repo.query!("DELETE FROM domain_events.outbox")
    :ok
  end

  # A row under the given transaction ID, as a fold or a restore leaves
  # one, rather than the test's own. Returns its position.
  defp insert_row!(transaction_id) do
    %{rows: [[sequence]]} =
      Repo.query!(
        "INSERT INTO domain_events.outbox (transaction_id, type, payload) " <>
          "VALUES ($1::xid8, 'NoteWritten', $2) RETURNING sequence",
        [transaction_id, %{notebook: "retention", note_id: 0, body: "Bring the tent"}]
      )

    %Position{transaction_id: transaction_id, sequence: sequence}
  end

  defp backdate!(published, occurred_at) do
    %{num_rows: 1} =
      Repo.query!("UPDATE domain_events.outbox SET occurred_at = $1 WHERE sequence = $2", [
        occurred_at,
        published.sequence
      ])

    :ok
  end

  # The confirm request of the Event `event_id`'s domain event at Event
  # version 1, done whole by `consumer`.
  defp completed_effect!(consumer, event_id) do
    key = %{effect: "confirm_request", event_id: event_id, event_version: 1}
    {:ok, :first} = OneTimeEffects.claim(consumer, key, Ecto.UUID.generate(), 25_000)
    OneTimeEffects.complete(consumer, key)
  end

  defp remaining_effect_event_ids(consumer) do
    %{rows: rows} =
      Repo.query!(
        "SELECT event_id::text FROM domain_events.one_time_effects WHERE consumer = $1",
        [consumer]
      )

    Enum.map(rows, fn [event_id] -> event_id end)
  end

  defp records_of(consumer) do
    count = fn table ->
      %{rows: [[count]]} =
        Repo.query!("SELECT count(*) FROM domain_events.#{table} WHERE consumer = $1", [consumer])

      count
    end

    %{
      checkpoints: count.("consumer_positions"),
      crash_records: count.("stream_crashes"),
      parked: count.("parked_stream_messages")
    }
  end

  defp remaining_sequences do
    %{rows: rows} = Repo.query!("SELECT sequence FROM domain_events.outbox ORDER BY sequence")
    Enum.map(rows, fn [sequence] -> sequence end)
  end
end
