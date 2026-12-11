defmodule Server.DomainEvents.AdoptRestoredRowsTest do
  # Runs apart from the async tests (async: false): the log is captured from
  # every process, and another test folding the outbox at the same time
  # would log its own warning.
  use Server.DataCase, async: false

  import ExUnit.CaptureLog

  alias Server.DomainEvents

  alias Server.DomainEvents.{
    ConsumerPositions,
    FrozenEvents,
    ParkedStreamMessages,
    Position,
    StreamCrashes,
    StreamCrashRow
  }

  alias Server.DomainEventsFixture, as: Fixture

  describe "adopt_restored_rows/0" do
    # A pg_dump restored into a new Postgres cluster keeps the transaction
    # IDs of the old one, which the new cluster has not reached: those rows
    # would sit behind the visibility horizon for possibly millions of
    # transactions, and new rows would sort before them.
    test "folds every row into transaction 0, in sequence order, when a row comes from another database" do
      notebook = Fixture.create_notebook!()
      expected_transaction_ids = [0, 0]
      # Rolled back with the test: only this test's rows are left.
      _deleted = Repo.query!("DELETE FROM domain_events.outbox")

      {:ok, _note_ids, [recorded]} =
        DomainEvents.transact(Fixture.write_notes(notebook, ["Bring the tent"]))

      restored_sequence = insert_restored_row!(notebook)

      {moved, log} = with_log(&DomainEvents.adopt_restored_rows/0)

      assert {moved, transaction_ids_by_sequence(notebook)} ==
               {2, Enum.zip([recorded.sequence, restored_sequence], expected_transaction_ids)}

      assert log =~ "[warning] moved 2 outbox rows into transaction 0"
    end

    # The fold reorders the restored history against every position with a
    # transaction above 0, so a consumer that loaded its checkpoint would
    # skip the restored rows it had not read yet.
    test "clears every consumer's checkpoint and names the consumers in its warning, when it moves rows" do
      notebook = Fixture.create_notebook!()
      consumer = "consumer_#{System.unique_integer([:positive])}"
      :ok = ConsumerPositions.save(consumer, %Position{transaction_id: 742, sequence: 18})
      _restored_sequence = insert_restored_row!(notebook)

      {_moved, log} = with_log(&DomainEvents.adopt_restored_rows/0)

      assert ConsumerPositions.fetch(consumer) == :none
      assert log =~ "cleared the stream checkpoints of #{consumer}"
    end

    # A parked stream message restored with the backup must still point at
    # its row, for a replay and for retention to hold it back.
    @tag :capture_log
    test "moves the positions of parked stream messages into transaction 0 with their rows" do
      notebook = Fixture.create_notebook!()
      consumer = "consumer_#{System.unique_integer([:positive])}"
      restored_transaction_id = 1_000_000_000_000
      restored_sequence = insert_restored_row!(notebook)
      restored = %Position{transaction_id: restored_transaction_id, sequence: restored_sequence}
      _parked = ParkedStreamMessages.park(consumer, restored, "** (RuntimeError) boom", 3)

      _moved = DomainEvents.adopt_restored_rows()

      assert Enum.map(ParkedStreamMessages.list(consumer: consumer), &Position.of/1) ==
               [%Position{transaction_id: 0, sequence: restored_sequence}]
    end

    # A held stream message is a parked stream message: it moves with its row and
    # stays tied to its frozen Event, which is keyed by Event, not by
    # position, so the fold leaves it as it is.
    @tag :capture_log
    test "moves the positions of held stream messages into transaction 0 with their rows, tied to their frozen Event" do
      notebook = Fixture.create_notebook!()
      consumer = "consumer_#{System.unique_integer([:positive])}"
      gathering_id = Ecto.UUID.generate()
      restored_sequence = insert_restored_row!(notebook, %{event_id: gathering_id})
      restored = %Position{transaction_id: 1_000_000_000_000, sequence: restored_sequence}
      error = "The domain event handler Bot.Notify failed: it returned :error"
      {:ok, frozen} = FrozenEvents.freeze(consumer, restored, gathering_id, error)

      _moved = DomainEvents.adopt_restored_rows()

      [held] = ParkedStreamMessages.list(consumer: consumer)

      assert {Position.of(held), held.frozen_event_id, FrozenEvents.frozen_event_ids(consumer)} ==
               {%Position{transaction_id: 0, sequence: restored_sequence}, frozen.id,
                MapSet.new([gathering_id])}
    end

    # Two records of one consumer at one sequence in two transactions of the
    # old history, which takes records parked at positions no row held (see
    # park/4): moving both would break the unique constraint, abort the fold
    # and so the server's start. The first parked moves, the other stays
    # where it is, pointing at nothing either way.
    test "moves one of two parked stream messages of one consumer at one sequence, and warns about the other" do
      notebook = Fixture.create_notebook!()
      consumer = "consumer_#{System.unique_integer([:positive])}"
      restored_sequence = insert_restored_row!(notebook)
      shared_sequence = restored_sequence + 1_000_000
      first = %Position{transaction_id: 1_000_000_000_001, sequence: shared_sequence}
      second = %Position{transaction_id: 1_000_000_000_002, sequence: shared_sequence}
      expected_positions = [%Position{transaction_id: 0, sequence: shared_sequence}, second]

      expected_warning =
        "left the parked stream message of consumer #{consumer} at position " <>
          "#{Position.to_string(second)} where it is"

      {_parked, _notices} =
        ParkedStreamMessages.park(consumer, first, "** (RuntimeError) boom", 3)

      {_parked, _notices} =
        ParkedStreamMessages.park(consumer, second, "** (RuntimeError) boom", 3)

      {_moved, log} = with_log(&DomainEvents.adopt_restored_rows/0)

      assert Enum.map(ParkedStreamMessages.list(consumer: consumer), &Position.of/1) ==
               expected_positions

      assert log =~ expected_warning
    end

    # Of two records of one consumer at one sequence, the one parked where
    # the row was is the stream message that crashed: it moves with its row,
    # whatever the order they were parked in, and the other, parked where
    # no row was, stays.
    @tag :capture_log
    test "moves, of two parked stream messages of one consumer at one sequence, the one whose position holds the outbox row" do
      notebook = Fixture.create_notebook!()
      consumer = "consumer_#{System.unique_integer([:positive])}"
      restored_sequence = insert_restored_row!(notebook)
      without_row = %Position{transaction_id: 1_000_000_000_001, sequence: restored_sequence}
      with_row = %Position{transaction_id: 1_000_000_000_000, sequence: restored_sequence}

      expected_positions = [
        %Position{transaction_id: 0, sequence: restored_sequence},
        without_row
      ]

      {_parked, _notices} =
        ParkedStreamMessages.park(consumer, without_row, "** (RuntimeError) boom", 3)

      {_parked, _notices} =
        ParkedStreamMessages.park(consumer, with_row, "** (RuntimeError) boom", 3)

      _moved = DomainEvents.adopt_restored_rows()

      assert Enum.map(ParkedStreamMessages.list(consumer: consumer), &Position.of/1) ==
               expected_positions
    end

    # Where neither record's position holds a row, the one a Janus admin
    # still has to deal with moves, whatever the order they were parked in.
    @tag :capture_log
    test "moves, of two parked stream messages of one consumer at one sequence, an open one over a closed one" do
      notebook = Fixture.create_notebook!()
      consumer = "consumer_#{System.unique_integer([:positive])}"
      restored_sequence = insert_restored_row!(notebook)
      shared_sequence = restored_sequence + 1_000_000
      dismissed = %Position{transaction_id: 1_000_000_000_001, sequence: shared_sequence}
      open = %Position{transaction_id: 1_000_000_000_002, sequence: shared_sequence}
      expected_open = [%Position{transaction_id: 0, sequence: shared_sequence}]

      {_parked, _notices} =
        ParkedStreamMessages.park(consumer, dismissed, "** (RuntimeError) boom", 3)

      {_parked, _notices} = ParkedStreamMessages.park(consumer, open, "** (RuntimeError) boom", 3)
      {:ok, _dismissed} = ParkedStreamMessages.dismiss(consumer, dismissed, "ada", "analyzed")

      _moved = DomainEvents.adopt_restored_rows()

      assert Enum.map(ParkedStreamMessages.list(consumer: consumer), &Position.of/1) ==
               expected_open
    end

    # A closed record left behind needs nothing from a Janus admin: it is
    # out of the default listing, and a dismissal of it is refused.
    test "warns about no closed parked stream message it leaves where it was" do
      notebook = Fixture.create_notebook!()
      consumer = "consumer_#{System.unique_integer([:positive])}"
      restored_sequence = insert_restored_row!(notebook)
      shared_sequence = restored_sequence + 1_000_000
      dismissed = %Position{transaction_id: 1_000_000_000_001, sequence: shared_sequence}
      open = %Position{transaction_id: 1_000_000_000_002, sequence: shared_sequence}
      left_warning = "left the parked stream message"

      {_parked, _notices} =
        ParkedStreamMessages.park(consumer, dismissed, "** (RuntimeError) boom", 3)

      {_parked, _notices} = ParkedStreamMessages.park(consumer, open, "** (RuntimeError) boom", 3)

      {{:ok, _dismissed}, _log} =
        with_log(fn -> ParkedStreamMessages.dismiss(consumer, dismissed, "ada", "analyzed") end)

      {_moved, log} = with_log(&DomainEvents.adopt_restored_rows/0)

      refute log =~ left_warning
    end

    # Crashes counted at positions of the old history no longer come in a
    # row once the checkpoints are cleared.
    @tag :capture_log
    test "clears every crash record when it moves rows" do
      notebook = Fixture.create_notebook!()
      consumer = "consumer_#{System.unique_integer([:positive])}"
      crash_position = %Position{transaction_id: 742, sequence: 18}

      {:ok, %{crashes: 1}} =
        StreamCrashes.report(consumer, crash_position, "** (RuntimeError) boom")

      _restored_sequence = insert_restored_row!(notebook)

      _moved = DomainEvents.adopt_restored_rows()

      assert Repo.get(StreamCrashRow, consumer) == nil
    end

    # It runs at every start of the server: a deploy must not send the bot
    # back to the start of the outbox.
    test "keeps every consumer's checkpoint when every row is this database's own" do
      consumer = "consumer_#{System.unique_integer([:positive])}"
      position = %Position{transaction_id: 742, sequence: 18}
      :ok = ConsumerPositions.save(consumer, position)

      _moved = DomainEvents.adopt_restored_rows()

      assert ConsumerPositions.fetch(consumer) == {:ok, position}
    end

    # It runs at every start of the server, so it must leave an outbox of
    # this database alone, and say nothing.
    test "changes nothing, and logs nothing, when every row is this database's own" do
      notebook = Fixture.create_notebook!()
      expected_moved = 0

      {:ok, _note_ids, [recorded]} =
        DomainEvents.transact(Fixture.write_notes(notebook, ["Bring the tent"]))

      {moved, log} = with_log(&DomainEvents.adopt_restored_rows/0)

      assert {moved, transaction_ids_by_sequence(notebook), log} ==
               {expected_moved, [{recorded.sequence, recorded.transaction_id}], ""}
    end
  end

  # The one place a test sets transaction_id by hand: a row as a restore
  # into a new cluster leaves it, its transaction ID far past any this
  # database has handed out. Returns its sequence.
  # `about` adds to the payload, such as the `event_id` of the Event a
  # frozen Event's held stream message is about.
  defp insert_restored_row!(notebook, about \\ %{}) do
    restored_transaction_id = 1_000_000_000_000
    payload = Map.merge(%{notebook: notebook, note_id: 0, body: "Restored"}, about)
    # A row about an Event carries its Event version, the first here.
    event_version = if Map.has_key?(about, :event_id), do: 1

    %{rows: [[sequence]]} =
      Repo.query!(
        "INSERT INTO domain_events.outbox (transaction_id, type, payload, event_version) " <>
          "VALUES ($1::xid8, 'NoteWritten', $2, $3) RETURNING sequence",
        [restored_transaction_id, payload, event_version]
      )

    sequence
  end

  defp transaction_ids_by_sequence(notebook) do
    %{rows: rows} =
      Repo.query!(
        "SELECT sequence, transaction_id FROM domain_events.outbox " <>
          "WHERE payload->>'notebook' = $1 ORDER BY sequence",
        [notebook]
      )

    Enum.map(rows, &List.to_tuple/1)
  end
end
