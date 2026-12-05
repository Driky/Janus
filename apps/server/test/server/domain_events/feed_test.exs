defmodule Server.DomainEvents.FeedTest do
  # The tests record events, which holds the outbox append lock until they
  # end (see Server.DomainEvents.Outbox): running them async gains nothing.
  use Server.DataCase, async: false

  alias Server.DomainEvents
  alias Server.DomainEvents.{Feed, StoredEvent}
  alias Server.DomainEventsFixture, as: Fixture

  describe "list_after/2" do
    test "returns the events recorded after a sequence number, in sequence order" do
      notebook = Fixture.create_notebook!()
      bodies = ["Bring the tent", "Bring the stove"]
      limit = 100

      {:ok, _note_ids, [first, second]} =
        DomainEvents.transact(Fixture.write_notes(notebook, bodies))

      %{rows: [[transaction_id]]} = Repo.query!("SELECT pg_current_xact_id()")

      expected =
        for published <- [first, second] do
          %StoredEvent{
            transaction_id: transaction_id,
            sequence: published.sequence,
            event_id: published.event_id,
            type: published.type,
            occurred_at: published.occurred_at,
            payload: %{
              "notebook" => notebook,
              "note_id" => published.event.note_id,
              "body" => published.event.body
            }
          }
        end

      assert Feed.list_after(first.sequence - 1, limit) == expected
    end

    # A reader orders the outbox by the transaction that wrote each row, so
    # every row must carry the ID of its own top-level transaction.
    test "gives each event the ID of the transaction that recorded it" do
      notebook = Fixture.create_notebook!()
      bodies = ["Bring the tent", "Bring the stove"]
      limit = 100

      {:ok, _note_ids, [first, _second]} =
        DomainEvents.transact(Fixture.write_notes(notebook, bodies))

      # The SQL sandbox runs the whole test in one transaction.
      %{rows: [[transaction_id]]} = Repo.query!("SELECT pg_current_xact_id()")

      listed = Feed.list_after(first.sequence - 1, limit)

      assert Enum.map(listed, & &1.transaction_id) == [transaction_id, transaction_id]
    end

    test "returns at most limit events, the first ones after the sequence number" do
      notebook = Fixture.create_notebook!()
      bodies = ["Bring the tent", "Bring the stove", "Bring the map"]
      limit = 2

      {:ok, _note_ids, [first, second, _third]} =
        DomainEvents.transact(Fixture.write_notes(notebook, bodies))

      listed = Feed.list_after(first.sequence - 1, limit)

      assert Enum.map(listed, & &1.sequence) == [first.sequence, second.sequence]
    end
  end

  describe "last_sequence/0" do
    test "returns the highest sequence number in the outbox" do
      notebook = Fixture.create_notebook!()
      bodies = ["Bring the tent", "Bring the stove"]

      {:ok, _note_ids, [_first, last]} =
        DomainEvents.transact(Fixture.write_notes(notebook, bodies))

      assert Feed.last_sequence() == last.sequence
    end

    # Before the first command records an event, or after the outbox was
    # restored from an empty backup.
    test "returns 0 when the outbox is empty" do
      expected = 0
      # Rolled back with the test.
      _deleted = Repo.query!("DELETE FROM domain_events.outbox")

      assert Feed.last_sequence() == expected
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
end
