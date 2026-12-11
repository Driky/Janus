defmodule Server.DomainEvents.FeedTest do
  use Server.DataCase, async: true

  alias Server.DomainEvents
  alias Server.DomainEvents.{Feed, Position, StoredEvent, VersionedDomainEvent}
  alias Server.DomainEventsFixture, as: Fixture
  alias Server.DomainEventsFixture.WireEvent

  describe "list_after/2" do
    test "returns the domain events past a position, in reading order" do
      notebook = Fixture.create_notebook!()
      bodies = ["Bring the tent", "Bring the stove"]
      limit = 100

      {:ok, _note_ids, [first, second]} =
        DomainEvents.transact(Fixture.write_notes(notebook, bodies))

      expected =
        for published <- [first, second] do
          %StoredEvent{
            transaction_id: published.transaction_id,
            sequence: published.sequence,
            event_id: published.event_id,
            event_version: nil,
            type: published.type,
            occurred_at: published.occurred_at,
            payload: %{
              "notebook" => notebook,
              "note_id" => published.event.note_id,
              "body" => published.event.body
            }
          }
        end

      assert Feed.list_after(just_before(first), limit) == {expected, :clear}
    end

    test "reads back the Event version of a domain event about an Event" do
      gathering_id = Ecto.UUID.generate()
      event_version = 3
      limit = 100

      domain_event =
        VersionedDomainEvent.new(
          WireEvent.new("RosterChanged", %{"event_id" => gathering_id}),
          event_version
        )

      {:ok, :recorded, [published]} =
        DomainEvents.transact(fn -> {:ok, :recorded, [domain_event]} end)

      {[listed], _horizon} = Feed.list_after(just_before(published), limit)

      assert listed.event_version == event_version
    end

    # A reader orders the outbox by the transaction that wrote each row, so
    # every row must carry the ID of its own top-level transaction.
    test "gives each domain event the ID of the transaction that recorded it" do
      notebook = Fixture.create_notebook!()
      bodies = ["Bring the tent", "Bring the stove"]
      limit = 100

      {:ok, _note_ids, [first, _second]} =
        DomainEvents.transact(Fixture.write_notes(notebook, bodies))

      # The SQL sandbox runs the whole test in one transaction.
      %{rows: [[transaction_id]]} = Repo.query!("SELECT pg_current_xact_id()")

      {listed, _horizon} = Feed.list_after(just_before(first), limit)

      assert Enum.map(listed, & &1.transaction_id) == [transaction_id, transaction_id]
    end

    test "returns at most limit domain events, the first ones past the position" do
      notebook = Fixture.create_notebook!()
      bodies = ["Bring the tent", "Bring the stove", "Bring the map"]
      limit = 2

      {:ok, _note_ids, [first, second, _third]} =
        DomainEvents.transact(Fixture.write_notes(notebook, bodies))

      {listed, _horizon} = Feed.list_after(just_before(first), limit)

      assert Enum.map(listed, & &1.sequence) == [first.sequence, second.sequence]
    end

    # The stream accepts any bigint sequence in a Last-Event-ID, and the
    # outbox's identity column is a bigint: a read must take one that does
    # not fit in 32 bits.
    test "reads past a position whose sequence does not fit in 32 bits" do
      notebook = Fixture.create_notebook!()
      largest_sequence = 9_223_372_036_854_775_807
      limit = 100

      {:ok, _note_ids, [published]} =
        DomainEvents.transact(Fixture.write_notes(notebook, ["Bring the tent"]))

      position = %Position{transaction_id: published.transaction_id, sequence: largest_sequence}

      assert {[], _horizon} = Feed.list_after(position, limit)
    end
  end

  describe "last_position/0" do
    test "returns the position of the last row in reading order" do
      notebook = Fixture.create_notebook!()
      bodies = ["Bring the tent", "Bring the stove"]

      {:ok, _note_ids, [_first, last]} =
        DomainEvents.transact(Fixture.write_notes(notebook, bodies))

      assert Feed.last_position() == Position.of(last)
    end

    # Before the first command records a domain event, or after the outbox was
    # restored from an empty backup.
    test "returns the start when the outbox is empty" do
      expected = Position.start()
      # Rolled back with the test.
      _deleted = Repo.query!("DELETE FROM domain_events.outbox")

      assert Feed.last_position() == expected
    end
  end

  describe "foreign?/1" do
    # A position from another database (a restore into a new Postgres
    # cluster, whose transaction IDs start low again, or another
    # environment) can carry a transaction ID this one has not handed out.
    test "takes a position whose transaction ID this database has not handed out yet for foreign" do
      # Far past this test database's transaction IDs, well below the
      # largest xid8.
      unreached_transaction_id = 1_000_000_000_000
      position = %Position{transaction_id: unreached_transaction_id, sequence: 1}

      assert Feed.foreign?(position)
    end

    # Only tests read in the transaction that recorded the domain events (the
    # SQL sandbox runs each test in one), and that transaction's ID can be at or
    # above xmax while no later transaction has ended: a stream test that
    # resumes after a domain event it recorded must not get a 400 for it.
    test "takes the position of a domain event the reading transaction recorded for this database's own" do
      notebook = Fixture.create_notebook!()

      {:ok, _note_ids, [published]} =
        DomainEvents.transact(Fixture.write_notes(notebook, ["Bring the tent"]))

      refute Feed.foreign?(Position.of(published))
    end
  end

  describe "retryable?/1" do
    # The database restarting, a connection dropped, a pool checkout that
    # timed out: the next read can succeed, so a reader retries.
    for {label, error} <- [
          {"a pool that could not hand out a connection",
           Macro.escape(DBConnection.ConnectionError.exception("connection not available"))},
          {"a connection failure",
           Macro.escape(%Postgrex.Error{postgres: %{code: :connection_failure, pg_code: "08006"}})},
          {"a protocol violation",
           Macro.escape(%Postgrex.Error{postgres: %{code: :protocol_violation, pg_code: "08P01"}})},
          {"an administrator shutting the database down",
           Macro.escape(%Postgrex.Error{postgres: %{code: :admin_shutdown, pg_code: "57P01"}})},
          {"a database that crashed",
           Macro.escape(%Postgrex.Error{postgres: %{code: :crash_shutdown, pg_code: "57P02"}})},
          {"a database still starting",
           Macro.escape(%Postgrex.Error{postgres: %{code: :cannot_connect_now, pg_code: "57P03"}})}
        ] do
      test "retries a read that failed on #{label}" do
        error = unquote(error)

        assert Feed.retryable?(error)
      end
    end

    # A migration that renamed the outbox, a role that lost its grant, a
    # bug: reading again cannot help, so a reader must fail where it shows.
    for {label, error} <- [
          {"a table that is not there",
           Macro.escape(%Postgrex.Error{postgres: %{code: :undefined_table, pg_code: "42P01"}})},
          {"a missing privilege",
           Macro.escape(%Postgrex.Error{
             postgres: %{code: :insufficient_privilege, pg_code: "42501"}
           })},
          {"an error that is not the database's", Macro.escape(%ArgumentError{message: "bad"})}
        ] do
      test "does not retry a read that failed on #{label}" do
        error = unquote(error)

        refute Feed.retryable?(error)
      end
    end
  end

  # The position just before a recorded domain event, so a read past it starts
  # with that domain event.
  defp just_before(published),
    do: %Position{transaction_id: published.transaction_id, sequence: published.sequence - 1}
end
