defmodule Server.DomainEvents.ConsumerProcessTest do
  # Runs apart from the async tests (async: false): the consumer's process
  # reads and writes through the test's own transaction, in shared sandbox
  # mode.
  use Server.DataCase, async: false

  alias Server.DomainEvents
  alias Server.DomainEvents.{Consumer, ConsumerPositions, Feed}
  alias Server.DomainEventsFixture, as: Fixture
  alias Server.DomainEventsFixture.ConsumerSpy

  # Long enough that no poll comes during a test that waits for something
  # else to make the consumer read.
  @no_poll 60_000

  test "hands the domain events recorded before it started to its handler once it starts" do
    consumer = new_consumer()
    notebook = new_notebook_reported()
    :ok = ConsumerPositions.save(consumer, Feed.last_position())

    {:ok, _note_ids, [written]} =
      DomainEvents.transact(Fixture.write_notes(notebook, ["Bring the tent"]))

    expected_envelope_id = written.event_id

    _pid =
      start_supervised!(
        {Consumer, consumer: consumer, handler: ConsumerSpy, poll_interval: @no_poll}
      )

    assert_receive {:handled, %{event_id: ^expected_envelope_id}}
  end

  # The wake-up a command broadcasts once it committed domain events, so
  # an event that took place is archived at once rather than at the poll.
  test "reads again when a command commits new domain events" do
    consumer = new_consumer()
    notebook = new_notebook_reported()
    :ok = ConsumerPositions.save(consumer, Feed.last_position())

    pid =
      start_supervised!(
        {Consumer, consumer: consumer, handler: ConsumerSpy, poll_interval: @no_poll}
      )

    _state = :sys.get_state(pid)

    {:ok, _note_ids, [written]} =
      DomainEvents.transact(Fixture.write_notes(notebook, ["Bring the tent"]))

    expected_envelope_id = written.event_id

    assert_receive {:handled, %{event_id: ^expected_envelope_id}}
  end

  # A consumer of its own, so no other test reads or moves its checkpoint.
  defp new_consumer, do: "test:consumer_#{System.unique_integer([:positive])}"

  defp new_notebook_reported do
    notebook = Fixture.create_notebook!()
    :ok = ConsumerSpy.report_to(notebook)
    notebook
  end
end
