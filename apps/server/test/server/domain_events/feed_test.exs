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

      expected =
        for published <- [first, second] do
          %StoredEvent{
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
end
