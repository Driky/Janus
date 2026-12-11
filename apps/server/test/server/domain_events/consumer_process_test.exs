defmodule Server.DomainEvents.ConsumerProcessTest do
  # Runs apart from the async tests (async: false): the consumer's process
  # reads and writes through the test's own transaction, in shared sandbox
  # mode.
  use Server.DataCase, async: false

  import ExUnit.CaptureLog

  alias Server.DomainEvents
  alias Server.DomainEvents.{Consumer, ConsumerPositions, Feed, Position, StreamCrashRow}
  alias Server.DomainEventsFixture, as: Fixture
  alias Server.DomainEventsFixture.ConsumerSpy
  alias Server.DomainEventsFixture.HeldBackOnceFeed

  # Long enough that no poll comes during a test that waits for something
  # else to make the consumer read.
  @no_poll 60_000
  # A PubSub no command announces its commits on, so a consumer
  # subscribed to it is never woken.
  @quiet_pubsub Server.DomainEvents.ConsumerProcessTest.QuietPubSub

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

  # The wake-up is best effort: it reaches only the nodes connected to
  # the one that committed, and none after a restart of the PubSub. The
  # poll is what makes the consumer durable.
  test "reads again at each poll interval with no wake-up" do
    consumer = new_consumer()
    notebook = new_notebook_reported()
    poll_interval = 50
    :ok = ConsumerPositions.save(consumer, Feed.last_position())
    _pubsub = start_supervised!({Phoenix.PubSub, name: @quiet_pubsub})

    pid =
      start_supervised!(
        {Consumer,
         consumer: consumer,
         handler: ConsumerSpy,
         poll_interval: poll_interval,
         pubsub: @quiet_pubsub}
      )

    _state = :sys.get_state(pid)

    {:ok, _note_ids, [written]} =
      DomainEvents.transact(Fixture.write_notes(notebook, ["Bring the tent"]))

    expected_envelope_id = written.event_id

    assert_receive {:handled, %{event_id: ^expected_envelope_id}}
  end

  # The database away for a moment: the consumer tries again soon, well
  # before the poll, rather than wait for a wake-up that may not come.
  test "tries again after a failure, long before the poll" do
    consumer = new_consumer()
    notebook = new_notebook_reported()
    failure_backoff = 10
    :ok = ConsumerPositions.save(consumer, Feed.last_position())
    _pubsub = start_supervised!({Phoenix.PubSub, name: @quiet_pubsub})

    {:ok, _note_ids, [written]} =
      DomainEvents.transact(Fixture.write_notes(notebook, ["database away once"]))

    expected_envelope_id = written.event_id

    {_pid, _log} =
      with_log(fn ->
        pid =
          start_supervised!(
            {Consumer,
             consumer: consumer,
             handler: ConsumerSpy,
             poll_interval: @no_poll,
             failure_backoff: failure_backoff,
             pubsub: @quiet_pubsub}
          )

        assert_receive {:handled, %{event_id: ^expected_envelope_id}}
        pid
      end)
  end

  # Members clicking commit domain events all the time: were each commit
  # to read again at once, a handler failing for a moment would crash
  # three times in a row, and be parked, within moments.
  test "waits out its backoff after a crash rather than read again when a command commits" do
    consumer = new_consumer()
    notebook = new_notebook_reported()
    expected_crashes = 1
    :ok = ConsumerPositions.save(consumer, Feed.last_position())

    {:ok, _note_ids, [crashing]} =
      DomainEvents.transact(Fixture.write_notes(notebook, ["crash"]))

    {crashes, _log} =
      with_log(fn ->
        pid =
          start_supervised!(
            {Consumer,
             consumer: consumer,
             handler: ConsumerSpy,
             poll_interval: @no_poll,
             failure_backoff: @no_poll}
          )

        _state = :sys.get_state(pid)

        {:ok, _note_ids, _published} =
          DomainEvents.transact(Fixture.write_notes(notebook, ["Bring the map"]))

        _state = :sys.get_state(pid)
        crashes_at(consumer, Position.of(crashing))
      end)

    assert crashes == expected_crashes
  end

  # The handler runs in the consumer's process, so a stray reply or :DOWN
  # a library call left behind can reach it: a crash would restart it, and
  # count toward the restart intensity of the supervisor it shares with
  # the endpoint.
  test "ignores a stray message, with a warning naming its kind, and lives on" do
    consumer = new_consumer()
    stray = {:stray_reply, %{"body" => "Bring the tent"}}

    expected_line =
      "[warning] consumer #{consumer} ignored a message it does not expect, a tuple tagged " <>
        ":stray_reply"

    {pid, log} =
      with_log(fn ->
        pid =
          start_supervised!(
            {Consumer, consumer: consumer, handler: ConsumerSpy, poll_interval: @no_poll}
          )

        _state = :sys.get_state(pid)
        send(pid, stray)
        _state = :sys.get_state(pid)
        pid
      end)

    ref = Process.monitor(pid)
    refute_received {:DOWN, ^ref, :process, ^pid, _reason}
    assert {log =~ expected_line, log =~ "Bring the tent"} == {true, false}
  end

  # Committed rows wait behind an older transaction still open, and
  # nothing wakes the consumer when it ends unless it recorded domain
  # events: most are short, so the consumer reads again soon.
  test "reads again soon, long before the poll, after a read held back by the visibility horizon" do
    consumer = new_consumer()
    notebook = new_notebook_reported()
    held_back_retry = 10
    :ok = HeldBackOnceFeed.report_to()
    :ok = ConsumerPositions.save(consumer, Feed.last_position())
    _pubsub = start_supervised!({Phoenix.PubSub, name: @quiet_pubsub})

    {:ok, _note_ids, [written]} =
      DomainEvents.transact(Fixture.write_notes(notebook, ["Bring the tent"]))

    expected_envelope_id = written.event_id

    _pid =
      start_supervised!(
        {Consumer,
         consumer: consumer,
         handler: ConsumerSpy,
         poll_interval: @no_poll,
         held_back_retry: held_back_retry,
         pubsub: @quiet_pubsub,
         feed: HeldBackOnceFeed}
      )

    assert_receive :held_back_read
    assert_receive {:handled, %{event_id: ^expected_envelope_id}}
  end

  # The wake-up reaches a consumer at once; the poll catches what it
  # missed within 5 seconds. The tests start the consumers themselves, so
  # one of the application's own never archives their events.
  test "polls every 5 seconds, backs off from 1 second to 1 minute, and is off in the tests" do
    expected = [
      enabled: false,
      failure_backoff: 1_000,
      held_back_retry: 50,
      max_failure_backoff: 60_000,
      poll_interval: 5_000
    ]

    options = Application.fetch_env!(:janus_server, Consumer)

    assert Enum.sort(options) == expected
  end

  # A consumer of its own, so no other test reads or moves its checkpoint.
  defp new_consumer, do: "test:consumer_#{System.unique_integer([:positive])}"

  # The crashes in a row the consumer's crash record counts at position,
  # 0 with no record there.
  defp crashes_at(consumer, position) do
    query =
      from crash in StreamCrashRow,
        where:
          crash.consumer == ^consumer and crash.transaction_id == ^position.transaction_id and
            crash.sequence == ^position.sequence,
        select: crash.crashes

    Repo.one(query) || 0
  end

  defp new_notebook_reported do
    notebook = Fixture.create_notebook!()
    :ok = ConsumerSpy.report_to(notebook)
    notebook
  end
end
