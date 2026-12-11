defmodule Server.DomainEvents.ConsumerTest do
  use Server.DataCase, async: true

  import ExUnit.CaptureLog

  alias Server.DomainEvents

  alias Server.DomainEvents.{
    Consumer,
    ConsumerPositions,
    Feed,
    ParkedStreamMessages,
    Position,
    StreamCrashes,
    StreamCrashRow
  }

  alias Server.DomainEventsFixture, as: Fixture
  alias Server.DomainEventsFixture.ConsumerSpy
  alias Server.DomainEventsFixture.FailingFeed
  alias Server.DomainEventsFixture.GiveBackExits
  alias Server.DomainEventsFixture.OvertakingFeed
  alias Server.DomainEventsFixture.ReportReplayFails
  alias Server.DomainEventsFixture.WireEvent

  describe "catch_up/3" do
    test "hands each domain event past the consumer's checkpoint to its handler, in reading order" do
      consumer = new_consumer()
      notebook = new_notebook_reported()
      bodies = ["Bring the tent", "Bring the stove"]
      :ok = ConsumerPositions.save(consumer, Feed.last_position())
      {:ok, _note_ids, published} = DomainEvents.transact(Fixture.write_notes(notebook, bodies))
      expected = Enum.map(published, & &1.event_id)

      _outcome = Consumer.catch_up(consumer, ConsumerSpy)

      assert handled() == expected
    end

    # The checkpoint is what a restart resumes after: once a domain event
    # was dealt with, the consumer never hands it on again.
    test "saves its checkpoint at the last domain event it handled" do
      consumer = new_consumer()
      notebook = new_notebook_reported()
      bodies = ["Bring the tent", "Bring the stove"]
      :ok = ConsumerPositions.save(consumer, Feed.last_position())

      {:ok, _note_ids, [_first, last]} =
        DomainEvents.transact(Fixture.write_notes(notebook, bodies))

      _outcome = Consumer.catch_up(consumer, ConsumerSpy)

      assert ConsumerPositions.fetch(consumer) == {:ok, Position.of(last)}
    end

    # A backlog is read a batch at a time, never loaded whole.
    test "reads batch after batch until one comes back short" do
      consumer = new_consumer()
      notebook = new_notebook_reported()
      bodies = ["Bring the tent", "Bring the stove", "Bring the map"]
      batch_size = 2
      :ok = ConsumerPositions.save(consumer, Feed.last_position())
      {:ok, _note_ids, published} = DomainEvents.transact(Fixture.write_notes(notebook, bodies))
      expected = Enum.map(published, & &1.event_id)

      _outcome = Consumer.catch_up(consumer, ConsumerSpy, batch_size: batch_size)

      assert handled() == expected
    end

    # A consumer deployed after domain events were recorded deals with
    # those the outbox still holds, and replaying beats losing them.
    test "reads from the start of the outbox while it has no checkpoint" do
      consumer = new_consumer()
      notebook = new_notebook_reported()
      bodies = ["Bring the tent", "Bring the stove"]
      {:ok, _note_ids, published} = DomainEvents.transact(Fixture.write_notes(notebook, bodies))
      expected = Enum.map(published, & &1.event_id)

      _outcome = Consumer.catch_up(consumer, ConsumerSpy)

      assert handled() == expected
    end

    # Two servers side by side during a rolling deploy run the same
    # consumer: the one that lags behind must not move the checkpoint back,
    # before a row the other one parked, which it would then handle again.
    test "keeps the checkpoint another server running the same consumer saved further along" do
      consumer = new_consumer()
      notebook = new_notebook_reported()
      bodies = ["Bring the tent", "Bring the stove"]
      :ok = ConsumerPositions.save(consumer, Feed.last_position())

      {:ok, _note_ids, [_first, last]} =
        DomainEvents.transact(Fixture.write_notes(notebook, bodies))

      last_position = Position.of(last)
      further_along = %Position{last_position | sequence: last_position.sequence + 1}
      :ok = OvertakingFeed.overtake(consumer, further_along)

      _outcome = Consumer.catch_up(consumer, ConsumerSpy, feed: OvertakingFeed)

      assert ConsumerPositions.fetch(consumer) == {:ok, further_along}
    end

    # A crash would happen again at the same domain event, so it is
    # counted on the server, as the bot's stream crashes are, and the
    # consumer stops there, its checkpoint kept before it, to try again.
    test "reports a crash on a domain event and stops there, its checkpoint kept before it" do
      consumer = new_consumer()
      notebook = new_notebook_reported()
      bodies = ["Bring the tent", "crash", "Bring the map"]
      :ok = ConsumerPositions.save(consumer, Feed.last_position())

      {:ok, _note_ids, [first, crashing, _last]} =
        DomainEvents.transact(Fixture.write_notes(notebook, bodies))

      expected =
        {[first.event_id], {:ok, Position.of(first)}, [{Position.of(crashing), 1}]}

      {_outcome, _log} = with_log(fn -> Consumer.catch_up(consumer, ConsumerSpy) end)

      assert {handled(), ConsumerPositions.fetch(consumer), crash_records(consumer)} == expected
    end

    # One poison row must not stop the consumer for ever: the third crash
    # in a row parks it, for a Janus admin to replay or dismiss, and the
    # consumer moves past it in the same catch-up.
    test "moves past a domain event parked at its third crash in a row, handling the ones after it" do
      consumer = new_consumer()
      notebook = new_notebook_reported()
      bodies = ["crash", "Bring the map"]
      :ok = ConsumerPositions.save(consumer, Feed.last_position())

      {:ok, _note_ids, [crashing, last]} =
        DomainEvents.transact(Fixture.write_notes(notebook, bodies))

      expected = {[last.event_id], {:ok, Position.of(last)}, [{Position.of(crashing), "open"}]}

      {_outcomes, _log} =
        with_log(fn ->
          for _catch_up <- 1..3, do: Consumer.catch_up(consumer, ConsumerSpy)
        end)

      parked =
        for record <- ParkedStreamMessages.list(consumer: consumer),
            do: {Position.of(record), record.status}

      assert {handled(), ConsumerPositions.fetch(consumer), parked} == expected
    end

    # The database away for a moment is no bug of the handler: counted as
    # a crash, it would park a domain event that only had to wait.
    test "stops at a domain event the database being away kept it from handling, reporting no crash" do
      consumer = new_consumer()
      notebook = new_notebook_reported()
      bodies = ["database away"]
      checkpoint = Feed.last_position()
      :ok = ConsumerPositions.save(consumer, checkpoint)
      {:ok, _note_ids, _published} = DomainEvents.transact(Fixture.write_notes(notebook, bodies))

      {outcome, _log} = with_log(fn -> Consumer.catch_up(consumer, ConsumerSpy) end)

      assert {outcome, ConsumerPositions.fetch(consumer), crash_records(consumer)} ==
               {:database_away, {:ok, checkpoint}, []}
    end

    # The crash record says what failed; the log says where, and whether
    # the consumer moved past it.
    test "logs an error naming the consumer, the position, the domain event and how many crashes in a row" do
      consumer = new_consumer()
      notebook = new_notebook_reported()
      bodies = ["crash"]
      :ok = ConsumerPositions.save(consumer, Feed.last_position())

      {:ok, _note_ids, [crashing]} =
        DomainEvents.transact(Fixture.write_notes(notebook, bodies))

      expected_line =
        "[error] consumer #{consumer} crashed handling the domain event at position " <>
          "#{Position.to_string(Position.of(crashing))}, NoteWritten, envelope ID " <>
          "#{crashing.event_id}, crash 1 in a row, so it stops there and tries it again: " <>
          "** (RuntimeError)\n"

      {_outcome, log} = with_log(fn -> Consumer.catch_up(consumer, ConsumerSpy) end)

      assert log =~ expected_line
    end

    # A generic runner cannot know what its handler's exceptions carry: a
    # MatchError holds the value it failed on, a Postgrex error the detail
    # of a constraint, with its key values. The module and the stack
    # frames' place say what failed.
    test "keeps the message of an exception its handler raised out of the log and the crash record" do
      consumer = new_consumer()
      notebook = new_notebook_reported()
      bodies = ["crash with the payload"]
      expected_banner = "** (MatchError)\n"
      :ok = ConsumerPositions.save(consumer, Feed.last_position())
      {:ok, _note_ids, _crashing} = DomainEvents.transact(Fixture.write_notes(notebook, bodies))

      {_outcome, log} = with_log(fn -> Consumer.catch_up(consumer, ConsumerSpy) end)

      %StreamCrashRow{error: recorded} = Repo.get(StreamCrashRow, consumer)

      assert {String.starts_with?(recorded, expected_banner), log =~ expected_banner,
              recorded =~ notebook, log =~ notebook} == {true, true, false, false}
    end

    test "logs a warning naming the domain event the database being away kept it from handling" do
      consumer = new_consumer()
      notebook = new_notebook_reported()
      bodies = ["database away"]
      :ok = ConsumerPositions.save(consumer, Feed.last_position())
      {:ok, _note_ids, [kept]} = DomainEvents.transact(Fixture.write_notes(notebook, bodies))

      expected_line =
        "[warning] consumer #{consumer} could not handle the domain event at position " <>
          "#{Position.to_string(Position.of(kept))}, the database is away; it tries again " <>
          "later: the connection to Postgres was lost"

      {_outcome, log} = with_log(fn -> Consumer.catch_up(consumer, ConsumerSpy) end)

      assert log =~ expected_line
    end

    # The telemetry event to alert on before a third crash parks it.
    test "emits a telemetry event for each crash of its handler, with the crashes in a row" do
      crash_event = [:server, :domain_events, :consumer, :crash]
      telemetry_ref = :telemetry_test.attach_event_handlers(self(), [crash_event])
      on_exit(fn -> :telemetry.detach(telemetry_ref) end)
      consumer = new_consumer()
      notebook = new_notebook_reported()
      bodies = ["crash"]
      :ok = ConsumerPositions.save(consumer, Feed.last_position())

      {:ok, _note_ids, [crashing]} =
        DomainEvents.transact(Fixture.write_notes(notebook, bodies))

      expected_metadata = %{
        consumer: consumer,
        position: Position.to_string(Position.of(crashing)),
        type: "NoteWritten",
        parked: false
      }

      {_outcome, _log} = with_log(fn -> Consumer.catch_up(consumer, ConsumerSpy) end)

      assert_received {^crash_event, ^telemetry_ref, %{count: 1, crashes: 1}, ^expected_metadata}
    end

    # A Janus admin's way to replay a parked stream message reaches a
    # consumer that runs in the server as it reaches the bot: the consumer
    # claims it, hands it to its handler again and reports the outcome.
    test "hands a parked domain event a Janus admin asked to replay to its handler, and reports it handled" do
      consumer = new_consumer()
      notebook = new_notebook_reported()
      payload = %{"notebook" => notebook, "body" => "Bring the tent"}

      {:ok, :recorded, [parked]} = record_sent(payload)

      position = Position.of(parked)
      error = "** (RuntimeError) a bug since fixed"

      {_reports, _log} =
        with_log(fn ->
          for _crash <- 1..3, do: StreamCrashes.report(consumer, position, error)
          ParkedStreamMessages.replay(consumer, position, "ada", wake: false)
        end)

      {_outcome, _log} = with_log(fn -> Consumer.catch_up(consumer, ConsumerSpy) end)

      [record] = ParkedStreamMessages.list(consumer: consumer, include_closed: true)
      assert {handled(), record.status} == {[parked.event_id], "replayed"}
    end

    # The cause is not fixed yet: the record opens again with the error,
    # for the Janus admin to replay again or dismiss, and the consumer
    # reads on.
    test "reports a replay its handler crashed on as failed, with the error, and reads on" do
      consumer = new_consumer()
      notebook = new_notebook_reported()
      payload = %{"notebook" => notebook, "body" => "crash"}
      {:ok, :recorded, [parked]} = record_sent(payload)
      position = Position.of(parked)

      {:ok, _note_ids, [later]} =
        DomainEvents.transact(Fixture.write_notes(notebook, ["Bring the map"]))

      expected_error = "** (RuntimeError)\n"

      {_parked, _log} =
        with_log(fn ->
          for _crash <- 1..3, do: StreamCrashes.report(consumer, position, "an earlier crash")
          ParkedStreamMessages.replay(consumer, position, "ada", wake: false)
        end)

      {_outcome, _log} = with_log(fn -> Consumer.catch_up(consumer, ConsumerSpy) end)

      [record] = ParkedStreamMessages.list(consumer: consumer)

      assert {handled(), record.status,
              String.starts_with?(record.last_replay_error, expected_error)} ==
               {[later.event_id], "open", true}
    end

    # The database away is no outcome of the replay: the claim is given
    # back, so the next catch-up hands it on again, and the catch-up stops.
    test "gives back a replay the database being away kept it from handling, and stops" do
      consumer = new_consumer()
      notebook = new_notebook_reported()
      payload = %{"notebook" => notebook, "body" => "database away"}
      {:ok, :recorded, [parked]} = record_sent(payload)
      position = Position.of(parked)

      {_parked, _log} =
        with_log(fn ->
          for _crash <- 1..3, do: StreamCrashes.report(consumer, position, "an earlier crash")
          ParkedStreamMessages.replay(consumer, position, "ada", wake: false)
        end)

      {outcome, _log} = with_log(fn -> Consumer.catch_up(consumer, ConsumerSpy) end)

      [record] = ParkedStreamMessages.list(consumer: consumer)
      assert {outcome, record.status, record.replay_sent_at} == {:database_away, "replaying", nil}
    end

    # The pool gone, the give back exits too: the replay stays claimed,
    # which nothing hands on again until a Janus admin asks for it again,
    # and the warning says so, never that it was given back.
    test "warns that a replay it could not give back stays claimed until a Janus admin asks for it again" do
      consumer = new_consumer()
      notebook = new_notebook_reported()
      payload = %{"notebook" => notebook, "body" => "database away"}
      {:ok, :recorded, [parked]} = record_sent(payload)
      position = Position.of(parked)

      expected_line =
        "[warning] consumer #{consumer} could not give back the replays at positions " <>
          "#{Position.to_string(position)}, so they stay claimed and nothing hands them on " <>
          "again until a Janus admin asks for them again: "

      {_parked, _log} =
        with_log(fn ->
          for _crash <- 1..3, do: StreamCrashes.report(consumer, position, "an earlier crash")
          ParkedStreamMessages.replay(consumer, position, "ada", wake: false)
        end)

      {outcome, log} =
        with_log(fn ->
          Consumer.catch_up(consumer, ConsumerSpy, parked_stream_messages: GiveBackExits)
        end)

      assert {outcome, log =~ expected_line, log =~ "given back"} == {:database_away, true, false}
    end

    # The database went away between the handler dealing with a replay
    # and the report of how it went: the replays claimed behind it were
    # not handed on, so they go back unsent, for the next catch-up.
    test "gives back the replays behind one whose outcome it could not report, and stops" do
      consumer = new_consumer()
      notebook = new_notebook_reported()

      {:ok, :recorded, [first]} =
        record_sent(%{"notebook" => notebook, "body" => "Bring the tent"})

      {:ok, :recorded, [second]} =
        record_sent(%{"notebook" => notebook, "body" => "Bring the map"})

      failure = %DBConnection.ConnectionError{message: "the connection to Postgres was lost"}
      :ok = ReportReplayFails.fail_with(failure)

      {_parked, _log} =
        with_log(fn ->
          for parked <- [first, second], position = Position.of(parked) do
            for _crash <- 1..3, do: StreamCrashes.report(consumer, position, "an earlier crash")
            ParkedStreamMessages.replay(consumer, position, "ada", wake: false)
          end
        end)

      {outcome, _log} =
        with_log(fn ->
          Consumer.catch_up(consumer, ConsumerSpy, parked_stream_messages: ReportReplayFails)
        end)

      [_first_record, second_record] = ParkedStreamMessages.list(consumer: consumer)

      assert {outcome, second_record.status, second_record.replay_sent_at} ==
               {:database_away, "replaying", nil}
    end

    # Its effect is applied, so the replay is not given back: it stays
    # replaying with no outcome, which nothing settles until a Janus admin
    # asks for it again, and the warning names it.
    test "warns that a replay whose outcome it could not report stays replaying until a Janus admin asks for it again" do
      consumer = new_consumer()
      notebook = new_notebook_reported()
      payload = %{"notebook" => notebook, "body" => "Bring the tent"}
      {:ok, :recorded, [parked]} = record_sent(payload)
      position = Position.of(parked)
      failure = %DBConnection.ConnectionError{message: "the connection to Postgres was lost"}
      :ok = ReportReplayFails.fail_with(failure)

      expected_line =
        "[warning] consumer #{consumer} handed the replay at position " <>
          "#{Position.to_string(position)} to its handler but could not report how it " <>
          "went, the database is away, so it stays replaying with no outcome until a " <>
          "Janus admin asks for it again: "

      {_parked, _log} =
        with_log(fn ->
          for _crash <- 1..3, do: StreamCrashes.report(consumer, position, "an earlier crash")
          ParkedStreamMessages.replay(consumer, position, "ada", wake: false)
        end)

      {outcome, log} =
        with_log(fn ->
          Consumer.catch_up(consumer, ConsumerSpy, parked_stream_messages: ReportReplayFails)
        end)

      assert {outcome, log =~ expected_line} == {:database_away, true}
    end

    # A missing table or grant is no database away: the same report fails
    # the same way until someone fixes it, so it is an error.
    test "logs an error when the report of a replay's outcome fails otherwise, and ends the catch-up with the failure" do
      consumer = new_consumer()
      notebook = new_notebook_reported()
      payload = %{"notebook" => notebook, "body" => "Bring the tent"}
      {:ok, :recorded, [parked]} = record_sent(payload)
      position = Position.of(parked)

      failure = %Postgrex.Error{
        postgres: %{
          code: :undefined_table,
          pg_code: "42P01",
          message: ~s|relation "domain_events.parked_stream_messages" does not exist|
        }
      }

      :ok = ReportReplayFails.fail_with(failure)

      expected_line =
        "[error] consumer #{consumer} handed the replay at position " <>
          "#{Position.to_string(position)} to its handler but could not report how it " <>
          "went, so it stays replaying with no outcome until a Janus admin asks for it " <>
          "again: ** (Postgrex.Error) undefined_table\n"

      {_parked, _log} =
        with_log(fn ->
          for _crash <- 1..3, do: StreamCrashes.report(consumer, position, "an earlier crash")
          ParkedStreamMessages.replay(consumer, position, "ada", wake: false)
        end)

      {outcome, log} =
        with_log(fn ->
          Consumer.catch_up(consumer, ConsumerSpy, parked_stream_messages: ReportReplayFails)
        end)

      assert {outcome, log =~ expected_line} == {:failed, true}
    end

    # The replays behind the one whose report failed were never handed to
    # the handler: the warning of their give back says why, which is not
    # the database away here.
    test "warns that it gives back the replays behind one whose outcome it could not report, as it stopped there" do
      consumer = new_consumer()
      notebook = new_notebook_reported()

      {:ok, :recorded, [first]} =
        record_sent(%{"notebook" => notebook, "body" => "Bring the tent"})

      {:ok, :recorded, [second]} =
        record_sent(%{"notebook" => notebook, "body" => "Bring the map"})

      failure = %Postgrex.Error{
        postgres: %{code: :insufficient_privilege, pg_code: "42501", message: "permission denied"}
      }

      :ok = ReportReplayFails.fail_with(failure)

      expected_line =
        "[warning] consumer #{consumer} did not hand the replays at positions " <>
          "#{Position.to_string(Position.of(second))} to its handler, as it stopped at " <>
          "the replay before them; they are given back and handed on again later"

      {_parked, _log} =
        with_log(fn ->
          for parked <- [first, second], position = Position.of(parked) do
            for _crash <- 1..3, do: StreamCrashes.report(consumer, position, "an earlier crash")
            ParkedStreamMessages.replay(consumer, position, "ada", wake: false)
          end
        end)

      {_outcome, log} =
        with_log(fn ->
          Consumer.catch_up(consumer, ConsumerSpy, parked_stream_messages: ReportReplayFails)
        end)

      assert log =~ expected_line
    end

    # A missing table or grant fails every read the same way: the consumer
    # says so as an error and lives on, rather than crash its process,
    # which would only restart it to fail the same way. Postgres's error
    # code says which, and holds no value.
    test "logs an error when a read of the outbox fails, and ends the catch-up with the failure" do
      consumer = new_consumer()

      failure = %Postgrex.Error{
        postgres: %{
          code: :undefined_table,
          pg_code: "42P01",
          message: ~s|relation "domain_events.outbox" does not exist|
        }
      }

      :ok = FailingFeed.fail_with(failure)

      expected_line =
        "[error] consumer #{consumer} could not catch up with the outbox; it tries again later: " <>
          "** (Postgrex.Error) undefined_table\n"

      {outcome, log} =
        with_log(fn -> Consumer.catch_up(consumer, ConsumerSpy, feed: FailingFeed) end)

      assert {outcome, log =~ expected_line} == {:failed, true}
    end

    test "warns when the database being away kept it from reading the outbox" do
      consumer = new_consumer()
      failure = %DBConnection.ConnectionError{message: "the connection to Postgres was lost"}
      :ok = FailingFeed.fail_with(failure)

      expected_line =
        "[warning] consumer #{consumer} could not catch up with the outbox, the database is " <>
          "away; it tries again later: the connection to Postgres was lost"

      {outcome, log} =
        with_log(fn -> Consumer.catch_up(consumer, ConsumerSpy, feed: FailingFeed) end)

      assert {outcome, log =~ expected_line} == {:database_away, true}
    end

    # A checkout's exit carries the pool, the caller's pid and the pool's
    # options: the warning says the call and the exit's reason, as a crash
    # is formatted, and none of those terms.
    test "warns of a checkout's exit by the call and the reason, without the pid or options it carries" do
      consumer = new_consumer()
      caller = self()
      pool_options = [pool_size: 10, database: "janus_secret_name"]

      :ok =
        FailingFeed.exit_with({:noproc, {DBConnection.Holder, :checkout, [caller, pool_options]}})

      expected_line =
        "[warning] consumer #{consumer} could not catch up with the outbox, the database is " <>
          "away; it tries again later: ** (exit) exited in: DBConnection.Holder.checkout/2\n" <>
          "    ** (EXIT) no process"

      {_outcome, log} =
        with_log(fn -> Consumer.catch_up(consumer, ConsumerSpy, feed: FailingFeed) end)

      assert {log =~ expected_line, log =~ inspect(caller), log =~ "janus_secret_name"} ==
               {true, false, false}
    end
  end

  # A consumer of its own, so no other test reads or moves its checkpoint.
  defp new_consumer, do: "test:consumer_#{System.unique_integer([:positive])}"

  defp new_notebook_reported do
    notebook = Fixture.create_notebook!()
    :ok = ConsumerSpy.report_to(notebook)
    notebook
  end

  defp crash_records(consumer),
    do:
      Repo.all(
        from crash in StreamCrashRow,
          where: crash.consumer == ^consumer,
          select:
            {%Position{transaction_id: crash.transaction_id, sequence: crash.sequence},
             crash.crashes}
      )

  # A domain event of a type the stream sends, as only those can be
  # replayed, with the payload given.
  defp record_sent(payload),
    do:
      DomainEvents.transact(fn ->
        {:ok, :recorded, [WireEvent.new("RosterChanged", payload)]}
      end)

  # The envelope IDs the spy reported, in the order it handled them.
  defp handled do
    receive do
      {:handled, stored} -> [stored.event_id | handled()]
    after
      0 -> []
    end
  end
end
