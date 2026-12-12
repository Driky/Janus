defmodule Server.DomainEvents.FrozenEventsTest do
  use Server.DataCase, async: true

  # Freezing logs a warning, which the tests that check it capture
  # themselves.
  @moduletag :capture_log

  import ExUnit.CaptureLog

  alias Server.DomainEvents.{
    ConsumerPositions,
    FrozenEventRow,
    FrozenEvents,
    Outbox,
    ParkedStreamMessageRow,
    ParkedStreamMessages,
    Position,
    StreamCrashes
  }

  alias Server.DomainEventsFixture
  alias Server.DomainEventsFixture.WireEvent

  @alert_after Application.compile_env!(:janus_server, [FrozenEvents, :alert_after])

  # The default alert_after, pinned once here; the tests read it from the
  # config, so they keep passing when it is tuned there.
  test "alerts the Janus admin 10 minutes into a critical failure by default" do
    assert @alert_after == :timer.minutes(10)
  end

  # The marker of the automatic retry's replays, pinned once here; the
  # tests use FrozenEvents.automatic_retry/0.
  test "names the automatic retry as who asks for its replays" do
    assert FrozenEvents.automatic_retry() == "automatic retry"
  end

  # The marker of the replay of a retry asked for now, pinned once here;
  # the tests use FrozenEvents.retry_asked_for/0.
  test "names a retry asked for now as who asks for its replay" do
    assert FrozenEvents.retry_asked_for() == "retry asked for"
  end

  # The marker of the resume's replays, pinned once here.
  test "names the resume as who asks for the replays of the held stream messages after the head" do
    assert FrozenEvents.resume() == "resume"
  end

  @janus_admin "ada"
  @reason "the notification went out by hand"
  @error "The domain event handler Bot.Notify failed on RosterChanged: it returned :error"

  describe "freeze/4" do
    # The stream message a critical handler failed on is the first held
    # back for its Event: a parked stream message of its own reason, tied to
    # the frozen Event, so that retention, the listing, replay and
    # dismissal keep working for it.
    test "parks the stream message as an open held stream message of the frozen Event, with the error" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      position = record!(gathering_id)

      {:ok, frozen} = FrozenEvents.freeze(consumer, position, gathering_id, @error)

      held = Repo.get_by!(ParkedStreamMessageRow, consumer: consumer)

      assert {frozen.status, frozen.event_id, Position.of(held), held.reason,
              held.frozen_event_id, held.status, held.error, held.event_id} ==
               {"frozen", gathering_id, position, "held", frozen.id, "open", @error, gathering_id}
    end

    # The consumer moves past the stream message once the server recorded
    # it, so a restart resumes after it, as after a parking.
    test "saves the consumer's checkpoint at the stream message's position" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      position = record!(gathering_id)

      {:ok, _frozen} = FrozenEvents.freeze(consumer, position, gathering_id, @error)

      assert ConsumerPositions.fetch(consumer) == {:ok, position}
    end

    # The schedule's first delay (config/config.exs): a cause that passes
    # within seconds, such as Discord away for a moment, needs nobody.
    test "sets the first retry 30 seconds after the freeze" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      position = record!(gathering_id)
      first_retry_delay = 30_000

      {:ok, frozen} = FrozenEvents.freeze(consumer, position, gathering_id, @error)

      assert {frozen.retries, DateTime.diff(frozen.next_retry_at, frozen.frozen_at, :millisecond)} ==
               {0, first_retry_delay}
    end

    # The alert's clock starts once the freeze is a critical failure: for
    # a freeze after one, at the freeze itself.
    test "keeps its frozen_at as the instant its freeze became a critical failure" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      position = record!(gathering_id)

      {:ok, frozen} = FrozenEvents.freeze(consumer, position, gathering_id, @error)

      assert Repo.get!(FrozenEventRow, frozen.id).critical_failure_at == frozen.frozen_at
    end

    # A second critical failure of an Event frozen already after one (the
    # other bot of a deploy) leaves the alert's clock where it started.
    test "keeps the instant its freeze became a critical failure when the Event is frozen again" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      first = record!(gathering_id)
      second = record!(gathering_id)
      {:ok, frozen} = FrozenEvents.freeze(consumer, first, gathering_id, @error)

      {:ok, again} = FrozenEvents.freeze(consumer, second, gathering_id, @error)

      assert {again.id, again.critical_failure_at} == {frozen.id, frozen.critical_failure_at}
    end

    # During a deploy the old and the new bot both handle the stream: the
    # second freeze of one Event reuses the record the first created.
    test "reuses the frozen record of an Event frozen already for the consumer, holding both stream messages" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      first = record!(gathering_id)
      second = record!(gathering_id)

      {:ok, frozen} = FrozenEvents.freeze(consumer, first, gathering_id, @error)
      {:ok, again} = FrozenEvents.freeze(consumer, second, gathering_id, @error)

      held = Repo.all(from parked in ParkedStreamMessageRow, where: parked.consumer == ^consumer)

      assert {again.id, Enum.map(held, & &1.frozen_event_id)} ==
               {frozen.id, [frozen.id, frozen.id]}
    end

    # An overlapping bot whose batch was read before the first freeze fails
    # on a later stream message of the Event while the head's retry is
    # replaying: the frozen Event has no next retry then, its replay's
    # outcome sets it.
    test "warns that a retry of the head is in flight when the Event is frozen again while its head is replaying" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      {:ok, frozen} = FrozenEvents.freeze(consumer, record!(gathering_id), gathering_id, @error)
      1 = FrozenEvents.retry_due(frozen.next_retry_at)
      second = record!(gathering_id)

      expected_line =
        "The consumer holds back the Event's later stream messages until this one is " <>
          "handled, a retry of its head being in flight."

      log =
        capture_log(fn ->
          {:ok, _frozen} = FrozenEvents.freeze(consumer, second, gathering_id, @error)
        end)

      assert log =~ expected_line
    end

    # Visible at once, but a warning: a failure that passes within minutes
    # alerts nobody (see the alert of report_replay).
    test "logs a warning naming the consumer, the Event, the stream message and the error, with the command that lists the frozen Events" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      position = record!(gathering_id)
      token = Position.to_string(position)

      log =
        capture_log(fn ->
          {:ok, _frozen} = FrozenEvents.freeze(consumer, position, gathering_id, @error)
        end)

      held = Repo.get_by!(ParkedStreamMessageRow, consumer: consumer)

      expected_line =
        "[warning] froze Event #{gathering_id} for consumer #{consumer}: a critical handler " <>
          "failed on the stream message at position #{token} (RosterChanged, envelope ID " <>
          "#{held.envelope_id}): #{@error}. The consumer holds back the Event's later stream " <>
          "messages until this one is handled, retried from"

      expected_command =
        ~s|List the frozen Events with bin/server eval 'Server.Release.frozen_events("#{consumer}")'|

      assert log =~ expected_line
      assert log =~ expected_command
    end

    test "emits a telemetry event naming the consumer, the Event, the cause and the stream message" do
      frozen_event = [:server, :domain_events, :frozen_event, :frozen]
      telemetry_ref = :telemetry_test.attach_event_handlers(self(), [frozen_event])
      on_exit(fn -> :telemetry.detach(telemetry_ref) end)
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      position = record!(gathering_id)

      {:ok, _frozen} = FrozenEvents.freeze(consumer, position, gathering_id, @error)

      held = Repo.get_by!(ParkedStreamMessageRow, consumer: consumer)

      expected_metadata = %{
        consumer: consumer,
        event_id: gathering_id,
        cause: "critical_failure",
        position: Position.to_string(position),
        type: "RosterChanged",
        envelope_id: held.envelope_id
      }

      assert_received {^frozen_event, ^telemetry_ref, %{count: 1}, ^expected_metadata}
    end

    # A consumer sent back to the start meets the Event's stream messages
    # again, and the stream marks them held: the frozen Event stays.
    test "keeps the frozen Event once the consumer's checkpoint is cleared" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      {:ok, _frozen} = FrozenEvents.freeze(consumer, record!(gathering_id), gathering_id, @error)

      [^consumer] = ConsumerPositions.reset(consumer)

      assert FrozenEvents.frozen_event_ids(consumer) == MapSet.new([gathering_id])
    end
  end

  describe "hold/3" do
    # A later stream message of a frozen Event waits behind its head, in
    # position order, never handled before it.
    test "holds back the stream message of an Event frozen for the consumer as an open held stream message of it" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      {:ok, frozen} = FrozenEvents.freeze(consumer, record!(gathering_id), gathering_id, @error)
      later = record!(gathering_id)

      answer = FrozenEvents.hold(consumer, later, gathering_id)

      held = Repo.get_by!(ParkedStreamMessageRow, consumer: consumer, sequence: later.sequence)

      assert {answer, held.reason, held.frozen_event_id, held.status, held.error} ==
               {{:ok, :held}, "held", frozen.id, "open", nil}
    end

    # The consumer does not dispatch it and keeps its position there: the
    # server saved it, so the consumer does not save it again.
    test "saves the consumer's checkpoint at the stream message held back" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      {:ok, _frozen} = FrozenEvents.freeze(consumer, record!(gathering_id), gathering_id, @error)
      later = record!(gathering_id)

      {:ok, :held} = FrozenEvents.hold(consumer, later, gathering_id)

      assert ConsumerPositions.fetch(consumer) == {:ok, later}
    end

    # The Event resumed after the consumer learnt it was frozen: the
    # consumer handles the stream message as any other.
    test "answers not_frozen and changes nothing for an Event not frozen for the consumer" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      position = record!(gathering_id)

      answer = FrozenEvents.hold(consumer, position, gathering_id)

      parked =
        Repo.all(from parked in ParkedStreamMessageRow, where: parked.consumer == ^consumer)

      assert {answer, parked, ConsumerPositions.fetch(consumer)} ==
               {{:ok, :not_frozen}, [], :none}
    end

    # A stream message read before one of its Event with a lower Event
    # version: the server checks it itself, and freezes the Event for
    # order, so the lower version is handled first.
    test "holds back an early stream message of an Event not frozen, freezing the Event for order" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      early = DomainEventsFixture.record_version!(gathering_id, 2)
      _awaited = DomainEventsFixture.record_version!(gathering_id, 1)

      answer = FrozenEvents.hold(consumer, early, gathering_id)

      held = Repo.get_by!(ParkedStreamMessageRow, consumer: consumer, sequence: early.sequence)
      frozen = Repo.get!(FrozenEventRow, held.frozen_event_id)

      assert {answer, held.reason, held.status, frozen.event_id, frozen.cause} ==
               {{:ok, :held}, "held", "open", gathering_id, "out_of_order"}
    end

    test "emits the frozen telemetry event with the cause out_of_order for a freeze for order" do
      frozen_event = [:server, :domain_events, :frozen_event, :frozen]
      telemetry_ref = :telemetry_test.attach_event_handlers(self(), [frozen_event])
      on_exit(fn -> :telemetry.detach(telemetry_ref) end)
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      early = DomainEventsFixture.record_version!(gathering_id, 2)
      _awaited = DomainEventsFixture.record_version!(gathering_id, 1)

      {:ok, :held} = FrozenEvents.hold(consumer, early, gathering_id)

      held = Repo.get_by!(ParkedStreamMessageRow, consumer: consumer)

      expected_metadata = %{
        consumer: consumer,
        event_id: gathering_id,
        cause: "out_of_order",
        position: Position.to_string(early),
        type: "RosterChanged",
        envelope_id: held.envelope_id
      }

      assert_received {^frozen_event, ^telemetry_ref, %{count: 1}, ^expected_metadata}
    end

    # The order a crash report takes the locks in too (see "a crash parked
    # at a held stream message"), so the two never wait in a circle.
    test "locks the frozen record, then the checkpoint and the crash record, before the parked record" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      {:ok, _frozen} = FrozenEvents.freeze(consumer, record!(gathering_id), gathering_id, @error)
      later = record!(gathering_id)
      expected_order = [:frozen_record, :checkpoint, :crash_record, :parked_record]

      queries = record_queries(fn -> FrozenEvents.hold(consumer, later, gathering_id) end)

      assert queries |> Enum.map(&lock_taken/1) |> Enum.reject(&is_nil/1) |> Enum.dedup() ==
               expected_order
    end

    # Two bots of a deploy hold the same stream message, and the replay of
    # a held stream message must not be dropped by the second hold.
    test "leaves a stream message held for the frozen Event already as it is" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      {:ok, _frozen} = FrozenEvents.freeze(consumer, record!(gathering_id), gathering_id, @error)
      later = record!(gathering_id)
      {:ok, :held} = FrozenEvents.hold(consumer, later, gathering_id)
      before = Repo.get_by!(ParkedStreamMessageRow, consumer: consumer, sequence: later.sequence)

      {:ok, :held} = FrozenEvents.hold(consumer, later, gathering_id)

      assert Repo.get_by!(ParkedStreamMessageRow, consumer: consumer, sequence: later.sequence) ==
               before
    end
  end

  describe "freeze/4, of an Event frozen for order" do
    # An overlapping bot that read its batch before the Event froze
    # dispatches a later stream message of it live, and a critical handler
    # fails on it: a critical failure from then on, whose first retry
    # waits the first delay, as any critical failure's does.
    test "sets the next retry the first delay after the critical failure" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      early = DomainEventsFixture.record_version!(gathering_id, 2)
      _awaited = DomainEventsFixture.record_version!(gathering_id, 1)
      failed = DomainEventsFixture.record_version!(gathering_id, 3)
      {:ok, :held} = FrozenEvents.hold(consumer, early, gathering_id)
      first_retry_delay = 30_000

      {:ok, frozen} = FrozenEvents.freeze(consumer, failed, gathering_id, @error)

      assert {frozen.cause, DateTime.diff(frozen.next_retry_at, frozen.updated_at, :millisecond)} ==
               {"critical_failure", first_retry_delay}
    end

    # The alert's clock starts at the critical failure, not at the freeze
    # for order before it.
    test "starts the alert's clock at the critical failure" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      early = DomainEventsFixture.record_version!(gathering_id, 2)
      _awaited = DomainEventsFixture.record_version!(gathering_id, 1)
      failed = DomainEventsFixture.record_version!(gathering_id, 3)
      {:ok, :held} = FrozenEvents.hold(consumer, early, gathering_id)

      {:ok, frozen} = FrozenEvents.freeze(consumer, failed, gathering_id, @error)

      assert frozen.critical_failure_at == frozen.updated_at
    end
  end

  describe "the head of a frozen Event" do
    # The Event's order is its versions', not the stream's: a lower version
    # held after a higher one is handled first.
    test "is its held stream message with the lowest Event version, whatever their positions" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      early = DomainEventsFixture.record_version!(gathering_id, 2)
      awaited = DomainEventsFixture.record_version!(gathering_id, 1)
      {:ok, :held} = FrozenEvents.hold(consumer, early, gathering_id)
      {:ok, :held} = FrozenEvents.hold(consumer, awaited, gathering_id)

      [%{head: head}] = FrozenEvents.list(consumer: consumer)

      assert Position.of(head) == awaited
    end
  end

  describe "retry_due/2, for a head a lower Event version follows" do
    # The lower version is still ahead of the consumer: replaying the head
    # now would hand it on before it. Not a failed retry, so nothing counts
    # toward an alert.
    test "asks for no replay of a head while an outbox row of its Event with a lower version lies past the checkpoint" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      early = DomainEventsFixture.record_version!(gathering_id, 2)
      _awaited = DomainEventsFixture.record_version!(gathering_id, 1)
      {:ok, :held} = FrozenEvents.hold(consumer, early, gathering_id)
      [%{frozen: frozen}] = FrozenEvents.list(consumer: consumer)
      due_at = DateTime.add(frozen.next_retry_at, 1, :second)

      requested = FrozenEvents.retry_due(due_at)

      not_retried = Repo.get!(FrozenEventRow, frozen.id)
      head = Repo.get_by!(ParkedStreamMessageRow, consumer: consumer)

      assert {requested, head.status, not_retried.retries} == {0, "open", 0}
    end
  end

  describe "ParkedStreamMessages.replay/4, of a head a lower Event version follows" do
    # A Janus admin replaying the head by hand would hand it on before the
    # lower version still ahead of the consumer, the misorder the freeze
    # for order exists to prevent: refused, naming the version awaited,
    # and the head left as it was, for the retry job once it is ready.
    test "refuses the replay while an outbox row of its Event with a lower version lies past the checkpoint" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      early = DomainEventsFixture.record_version!(gathering_id, 2)
      _awaited = DomainEventsFixture.record_version!(gathering_id, 1)
      awaited_version = 1
      {:ok, :held} = FrozenEvents.hold(consumer, early, gathering_id)

      refusal = ParkedStreamMessages.replay(consumer, early, @janus_admin)

      head = Repo.get_by!(ParkedStreamMessageRow, consumer: consumer)

      assert {refusal, head.status, head.replays} ==
               {{:error, {:not_ready, awaited_version}}, "open", 0}
    end
  end

  describe "ParkedStreamMessages.dismiss/4, of a head a lower Event version follows" do
    # A dismissal hands nothing on, so it cannot put the head before the
    # lower version: a Janus admin may settle an Event frozen for order so.
    test "dismisses the head while an outbox row of its Event with a lower version lies past the checkpoint" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      early = DomainEventsFixture.record_version!(gathering_id, 2)
      _awaited = DomainEventsFixture.record_version!(gathering_id, 1)
      {:ok, :held} = FrozenEvents.hold(consumer, early, gathering_id)

      {:ok, dismissed} = ParkedStreamMessages.dismiss(consumer, early, @janus_admin, @reason)

      assert dismissed.status == "dismissed"
    end
  end

  describe "retry_due/2, for an Event frozen for order" do
    # Nothing failed: the lower version is handled as soon as the consumer
    # has reached it, not after the delay a failure waits.
    test "asks at once for the replay of its head once the consumer has reached the lower versions" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      early = DomainEventsFixture.record_version!(gathering_id, 2)
      awaited = DomainEventsFixture.record_version!(gathering_id, 1)
      {:ok, :held} = FrozenEvents.hold(consumer, early, gathering_id)
      {:ok, :held} = FrozenEvents.hold(consumer, awaited, gathering_id)
      [%{frozen: frozen}] = FrozenEvents.list(consumer: consumer)

      requested = FrozenEvents.retry_due(frozen.frozen_at)

      replaying = Repo.get_by!(ParkedStreamMessageRow, consumer: consumer, status: "replaying")

      assert {requested, Position.of(replaying)} == {1, awaited}
    end
  end

  describe "retry_due/2, for the first replay of the head of an Event frozen for order" do
    # Nothing failed yet: its first replay hands it on, as a resume does,
    # so a failure of it starts the schedule of a critical failure from no
    # retry.
    test "asks for it as a resume, counting no retry" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      early = DomainEventsFixture.record_version!(gathering_id, 2)
      awaited = DomainEventsFixture.record_version!(gathering_id, 1)
      {:ok, :held} = FrozenEvents.hold(consumer, early, gathering_id)
      {:ok, :held} = FrozenEvents.hold(consumer, awaited, gathering_id)
      [%{frozen: frozen}] = FrozenEvents.list(consumer: consumer)
      expected = {FrozenEvents.resume(), 0}

      1 = FrozenEvents.retry_due(frozen.frozen_at)

      replaying = Repo.get_by!(ParkedStreamMessageRow, consumer: consumer, status: "replaying")
      retried = Repo.get!(FrozenEventRow, frozen.id)

      assert {replaying.replay_requested_by, retried.retries} == expected
    end
  end

  describe "retry_due/2, for a next head found not ready once the head before it was handled" do
    # The outcome of the head before it would have asked for it as a
    # resume, had it been ready: waiting for a lower version changes
    # nothing to that, so a failure of it starts the schedule from no
    # retry. Here the lower version was handled live by an overlapping bot
    # that read it before the Event froze.
    test "asks for it as a resume, counting no retry" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      failed = DomainEventsFixture.record_version!(gathering_id, 1)
      next = DomainEventsFixture.record_version!(gathering_id, 3)
      between = DomainEventsFixture.record_version!(gathering_id, 2)
      {:ok, frozen} = FrozenEvents.freeze(consumer, failed, gathering_id, @error)
      {:ok, :held} = FrozenEvents.hold(consumer, next, gathering_id)
      1 = FrozenEvents.retry_due(frozen.next_retry_at)
      :ok = ParkedStreamMessages.report_replay(consumer, failed, 1, :handled)
      :ok = ConsumerPositions.save(consumer, between)
      expected = {next, FrozenEvents.resume(), 0}

      1 = FrozenEvents.retry_due(DateTime.utc_now())

      replaying = Repo.get_by!(ParkedStreamMessageRow, consumer: consumer, status: "replaying")
      retried = Repo.get!(FrozenEventRow, frozen.id)

      assert {Position.of(replaying), replaying.replay_requested_by, retried.retries} == expected
    end
  end

  describe "the outcome handled of a held stream message's replay, for a next head a lower Event version follows" do
    # The next head waits until the consumer reached the version between,
    # which the retry job then replays first.
    test "asks for no replay of the next head while an outbox row of its Event with a lower version lies past the checkpoint" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      early = DomainEventsFixture.record_version!(gathering_id, 3)
      first = DomainEventsFixture.record_version!(gathering_id, 1)
      _between = DomainEventsFixture.record_version!(gathering_id, 2)
      {:ok, :held} = FrozenEvents.hold(consumer, early, gathering_id)
      {:ok, :held} = FrozenEvents.hold(consumer, first, gathering_id)
      [%{frozen: frozen}] = FrozenEvents.list(consumer: consumer)
      1 = FrozenEvents.retry_due(frozen.frozen_at)

      :ok = ParkedStreamMessages.report_replay(consumer, first, 1, :handled)

      waiting = Repo.get_by!(ParkedStreamMessageRow, consumer: consumer, sequence: early.sequence)
      still = Repo.get!(FrozenEventRow, frozen.id)

      assert {waiting.status, still.status} == {"open", "frozen"}
    end
  end

  describe "the outcome failed of a held stream message's replay, for an Event frozen for order" do
    # Its head failed a critical handler: a critical failure from now on,
    # with the retry schedule and the alert of one, and its organizers told.
    test "makes the cause of the frozen Event critical_failure" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      early = DomainEventsFixture.record_version!(gathering_id, 2)
      awaited = DomainEventsFixture.record_version!(gathering_id, 1)
      {:ok, :held} = FrozenEvents.hold(consumer, early, gathering_id)
      {:ok, :held} = FrozenEvents.hold(consumer, awaited, gathering_id)
      [%{frozen: frozen}] = FrozenEvents.list(consumer: consumer)
      1 = FrozenEvents.retry_due(frozen.frozen_at)

      :ok = ParkedStreamMessages.report_replay(consumer, awaited, 1, {:failed, @error})

      assert Repo.get!(FrozenEventRow, frozen.id).cause == "critical_failure"
    end

    # An Event frozen for order is out of the alert until a replay of it
    # fails: the alert's clock starts at that failure, not at the freeze.
    test "starts the alert's clock at the failure" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      early = DomainEventsFixture.record_version!(gathering_id, 2)
      awaited = DomainEventsFixture.record_version!(gathering_id, 1)
      {:ok, :held} = FrozenEvents.hold(consumer, early, gathering_id)
      {:ok, :held} = FrozenEvents.hold(consumer, awaited, gathering_id)
      [%{frozen: frozen}] = FrozenEvents.list(consumer: consumer)
      1 = FrozenEvents.retry_due(frozen.frozen_at)

      :ok = ParkedStreamMessages.report_replay(consumer, awaited, 1, {:failed, @error})

      failed = Repo.get!(FrozenEventRow, frozen.id)

      assert {frozen.critical_failure_at, failed.critical_failure_at} == {nil, failed.updated_at}
    end
  end

  describe "frozen?/1" do
    # An Event frozen for order is held back for milliseconds, as a rule,
    # and nothing failed: its organizers are not told its updates are paused.
    test "is false for an Event frozen for order only" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      early = DomainEventsFixture.record_version!(gathering_id, 2)
      _awaited = DomainEventsFixture.record_version!(gathering_id, 1)
      {:ok, :held} = FrozenEvents.hold(consumer, early, gathering_id)

      assert FrozenEvents.frozen?(gathering_id) == false
    end
  end

  describe "retry_due/2" do
    # The retry reuses the replay of a parked stream message: the
    # consumer's stream claims it once and sends it as event: replay.
    test "asks for the replay of the head of a frozen Event whose retry is due, as the automatic retry" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      head = record!(gathering_id)
      {:ok, frozen} = FrozenEvents.freeze(consumer, head, gathering_id, @error)
      due_at = DateTime.add(frozen.next_retry_at, 1, :second)

      _requested = FrozenEvents.retry_due(due_at)

      replaying = Repo.get_by!(ParkedStreamMessageRow, consumer: consumer)
      retried = Repo.get!(FrozenEventRow, frozen.id)

      assert {replaying.status, replaying.replay_requested_by, replaying.replays, retried.retries,
              retried.next_retry_at} ==
               {"replaying", FrozenEvents.automatic_retry(), 1, 1, nil}
    end

    test "asks for no replay of a head whose retry is not due yet" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      {:ok, frozen} = FrozenEvents.freeze(consumer, record!(gathering_id), gathering_id, @error)
      before_due = DateTime.add(frozen.next_retry_at, -1, :second)

      _requested = FrozenEvents.retry_due(before_due)

      assert Repo.get_by!(ParkedStreamMessageRow, consumer: consumer).status == "open"
    end

    # A bot that stopped while it handled the replay never reports its
    # outcome: past the stuck replay timeout, 10 minutes, the retry asks
    # for it again.
    test "asks again for the replay of a head sent more than 10 minutes ago and still without an outcome" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      {:ok, frozen} = FrozenEvents.freeze(consumer, record!(gathering_id), gathering_id, @error)
      1 = FrozenEvents.retry_due(frozen.next_retry_at)
      sent_at = DateTime.add(frozen.next_retry_at, 1, :second)
      [_claimed] = ParkedStreamMessages.claim_replays(consumer, sent_at)
      stuck_at = DateTime.add(sent_at, 10 * 60 + 1, :second)

      requested = FrozenEvents.retry_due(stuck_at)

      replaying = Repo.get_by!(ParkedStreamMessageRow, consumer: consumer)

      assert {requested, replaying.status, replaying.replays, replaying.replay_sent_at,
              replaying.replay_requested_by, Repo.get!(FrozenEventRow, frozen.id).retries} ==
               {1, "replaying", 2, nil, FrozenEvents.automatic_retry(), 2}
    end

    # A lagging overlapping bot held a stream message below the one
    # replaying, which became the head; the bot that got the replay then
    # stopped. The stuck replay is asked for again all the same, so the
    # Event never stays frozen with nothing driving it.
    test "asks again for a stuck replay of a held stream message below which another became the head" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      below = record!(gathering_id)
      failed = record!(gathering_id)
      {:ok, frozen} = FrozenEvents.freeze(consumer, failed, gathering_id, @error)
      1 = FrozenEvents.retry_due(frozen.next_retry_at)
      sent_at = DateTime.add(frozen.next_retry_at, 1, :second)
      [_claimed] = ParkedStreamMessages.claim_replays(consumer, sent_at)
      {:ok, :held} = FrozenEvents.hold(consumer, below, gathering_id)
      stuck_at = DateTime.add(sent_at, 10 * 60 + 1, :second)

      requested = FrozenEvents.retry_due(stuck_at)

      replaying =
        Repo.get_by!(ParkedStreamMessageRow, consumer: consumer, sequence: failed.sequence)

      assert {requested, replaying.replays, replaying.replay_sent_at,
              Repo.get!(FrozenEventRow, frozen.id).retries} == {1, 2, nil, 2}
    end

    # A replay its stream claimed but could not send (its outbox row is no
    # domain event the stream sends, after a deploy dropped the type since
    # the retry asked for it) opens the head again with no next retry: the
    # retry job schedules one, so no frozen Event is left with nothing
    # driving it.
    test "schedules the next retry of a frozen Event that has none and no replay in flight" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      {:ok, frozen} = FrozenEvents.freeze(consumer, record!(gathering_id), gathering_id, @error)
      1 = FrozenEvents.retry_due(frozen.next_retry_at)
      sent_at = DateTime.add(frozen.next_retry_at, 1, :second)
      [claimed] = ParkedStreamMessages.claim_replays(consumer, sent_at)
      :ok = ParkedStreamMessages.reopen_unsendable_replay(consumer, claimed, sent_at)
      checked_at = DateTime.add(sent_at, 1, :second)
      second_retry_delay = 60_000

      requested = FrozenEvents.retry_due(checked_at)

      scheduled = Repo.get!(FrozenEventRow, frozen.id)

      assert {requested, DateTime.diff(scheduled.next_retry_at, checked_at, :millisecond)} ==
               {0, second_retry_delay}
    end

    test "warns that a held stream message whose replay is asked for again may be handled twice" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      head = record!(gathering_id)
      {:ok, frozen} = FrozenEvents.freeze(consumer, head, gathering_id, @error)
      1 = FrozenEvents.retry_due(frozen.next_retry_at)
      sent_at = DateTime.add(frozen.next_retry_at, 1, :second)
      [_claimed] = ParkedStreamMessages.claim_replays(consumer, sent_at)
      stuck_at = DateTime.add(sent_at, 10 * 60 + 1, :second)

      expected_line =
        "[warning] asked again for the replay of a held stream message of Event " <>
          "#{gathering_id} of consumer #{consumer}, the one at position " <>
          "#{Position.to_string(head)}: its replay " <>
          "was sent at #{DateTime.to_iso8601(sent_at)} and has no outcome yet, so the consumer " <>
          "may have stopped while it handled it, and may handle it twice"

      log = capture_log(fn -> 1 = FrozenEvents.retry_due(stuck_at) end)

      assert log =~ expected_line
    end

    # A Janus admin deleted the outbox row of a replaying held stream
    # message by hand, and the bot that got its replay stopped: the stuck
    # replay cannot be asked for again. It opens again with why, as a
    # failed retry would, so the head and schedule rules take over rather
    # than the job finding it stuck at every tick.
    test "opens a stuck replay that cannot be replayed again with why, counting it as a failed retry" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      head = record!(gathering_id)
      third_retry_delay = 120_000
      why = "its outbox row is gone, so there is nothing to hand on"
      {:ok, frozen} = FrozenEvents.freeze(consumer, head, gathering_id, @error)
      1 = FrozenEvents.retry_due(frozen.next_retry_at)
      sent_at = DateTime.add(frozen.next_retry_at, 1, :second)
      [_claimed] = ParkedStreamMessages.claim_replays(consumer, sent_at)
      :ok = delete_outbox_row!(head)
      stuck_at = DateTime.add(sent_at, 10 * 60 + 1, :second)

      _requested = FrozenEvents.retry_due(stuck_at)

      reopened = Repo.get_by!(ParkedStreamMessageRow, consumer: consumer)
      failed = Repo.get!(FrozenEventRow, frozen.id)

      assert {reopened.status, reopened.last_replay_error, failed.retries, failed.last_error,
              DateTime.diff(failed.next_retry_at, stuck_at, :millisecond)} ==
               {"open", why, 2, why, third_retry_delay}
    end

    # Counted, the retries that cannot ask for the head's replay grow the
    # delay as failed ones do; the Janus admin hears of a head nobody can
    # replay by the alert, which comes by time.
    test "counts a retry that cannot ask for the replay of an open head as a failed one" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      head = record!(gathering_id)
      why = "its outbox row is gone, so there is nothing to hand on"
      {:ok, frozen} = FrozenEvents.freeze(consumer, head, gathering_id, @error)
      :ok = delete_outbox_row!(head)

      0 = FrozenEvents.retry_due(frozen.next_retry_at)

      failed = Repo.get!(FrozenEventRow, frozen.id)

      assert {failed.retries, failed.last_error,
              Repo.get_by!(ParkedStreamMessageRow, consumer: consumer).last_replay_error} ==
               {1, why, why}
    end

    # The Janus admin hears which held stream message cannot be replayed,
    # that it is the head, and how to dismiss it.
    test "warns that the held stream message it cannot replay is the head, with the command that dismisses it" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      head = record!(gathering_id)
      token = Position.to_string(head)
      {:ok, frozen} = FrozenEvents.freeze(consumer, head, gathering_id, @error)
      :ok = delete_outbox_row!(head)

      expected_line =
        "[warning] cannot replay the held stream message at position #{token} of Event " <>
          "#{gathering_id} of consumer #{consumer}: its outbox row is gone, so there is " <>
          "nothing to hand on. It is open again, and the Event stays frozen, retried on the " <>
          "schedule. It is the head: dismiss it with bin/server eval " <>
          ~s|'Server.Release.dismiss_parked_stream_message("#{consumer}", "#{token}", | <>
          ~s|"<Janus admin>", "<reason>")'|

      log = capture_log(fn -> 0 = FrozenEvents.retry_due(frozen.next_retry_at) end)

      assert log =~ expected_line
    end

    # A lagging overlapping bot held a stream message below the stuck one:
    # the Janus admin hears the one that cannot be replayed is not the
    # head, which is retried first, and is not told to dismiss the head,
    # which may be handled well.
    test "warns that the held stream message it cannot replay is not the head, naming the head" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      below = record!(gathering_id)
      stuck = record!(gathering_id)
      token = Position.to_string(stuck)
      {:ok, frozen} = FrozenEvents.freeze(consumer, stuck, gathering_id, @error)
      1 = FrozenEvents.retry_due(frozen.next_retry_at)
      sent_at = DateTime.add(frozen.next_retry_at, 1, :second)
      [_claimed] = ParkedStreamMessages.claim_replays(consumer, sent_at)
      {:ok, :held} = FrozenEvents.hold(consumer, below, gathering_id)
      :ok = delete_outbox_row!(stuck)
      stuck_at = DateTime.add(sent_at, 10 * 60 + 1, :second)

      expected_line =
        "[warning] cannot replay the held stream message at position #{token} of Event " <>
          "#{gathering_id} of consumer #{consumer}: its outbox row is gone, so there is " <>
          "nothing to hand on. It is open again, and the Event stays frozen, retried on the " <>
          "schedule. It is not the head: the head is the stream message at position " <>
          "#{Position.to_string(below)}, which is retried first. Once this one is the head, " <>
          "dismiss it with bin/server eval " <>
          ~s|'Server.Release.dismiss_parked_stream_message("#{consumer}", "#{token}", | <>
          ~s|"<Janus admin>", "<reason>")'|

      log = capture_log(fn -> 0 = FrozenEvents.retry_due(stuck_at) end)

      assert log =~ expected_line
    end

    # A lagging overlapping bot held a stream message below the stuck one,
    # which cannot be replayed: once it opened again, the head below is
    # retried on the schedule, rather than starved by the stuck one.
    test "retries the head below a stuck replay that cannot be replayed once it opened again" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      below = record!(gathering_id)
      stuck = record!(gathering_id)
      {:ok, frozen} = FrozenEvents.freeze(consumer, stuck, gathering_id, @error)
      1 = FrozenEvents.retry_due(frozen.next_retry_at)
      sent_at = DateTime.add(frozen.next_retry_at, 1, :second)
      [_claimed] = ParkedStreamMessages.claim_replays(consumer, sent_at)
      {:ok, :held} = FrozenEvents.hold(consumer, below, gathering_id)
      :ok = delete_outbox_row!(stuck)
      stuck_at = DateTime.add(sent_at, 10 * 60 + 1, :second)
      0 = FrozenEvents.retry_due(stuck_at)
      due_at = Repo.get!(FrozenEventRow, frozen.id).next_retry_at

      requested = FrozenEvents.retry_due(due_at)

      head = Repo.get_by!(ParkedStreamMessageRow, consumer: consumer, sequence: below.sequence)

      assert {requested, head.status, head.replay_requested_by} ==
               {1, "replaying", FrozenEvents.automatic_retry()}
    end

    # Retention keeps a held stream message's row, but a Janus admin can delete it
    # by hand: the head cannot be replayed, and must not stop the retries
    # of the other frozen Events.
    test "warns of a head whose outbox row is gone, schedules its next retry and retries the others" do
      consumer = unique_consumer()
      gone_id = Ecto.UUID.generate()
      other_id = Ecto.UUID.generate()
      gone = record!(gone_id)
      {:ok, gone_frozen} = FrozenEvents.freeze(consumer, gone, gone_id, @error)
      {:ok, _other_frozen} = FrozenEvents.freeze(consumer, record!(other_id), other_id, @error)

      {1, _rows} =
        Repo.delete_all(
          from row in Server.DomainEvents.OutboxRow,
            where: row.transaction_id == ^gone.transaction_id and row.sequence == ^gone.sequence
        )

      due_at = DateTime.add(gone_frozen.next_retry_at, 1, :second)

      log = capture_log(fn -> 1 = FrozenEvents.retry_due(due_at) end)

      assert {log =~
                "cannot replay the held stream message at position #{Position.to_string(gone)} " <>
                  "of Event #{gone_id} of consumer #{consumer}",
              DateTime.after?(Repo.get!(FrozenEventRow, gone_frozen.id).next_retry_at, due_at)} ==
               {true, true}
    end
  end

  describe "retry_now/3" do
    # The organizer's Refresh drew the post the head failed to draw: the
    # retry job asks for the head's replay at its next tick, rather than
    # wait up to 10 minutes for the next scheduled retry, while the counts
    # on the post stay paused.
    test "makes the next retry of a frozen Event whose head is open due now" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      {:ok, frozen} = FrozenEvents.freeze(consumer, record!(gathering_id), gathering_id, @error)
      now = DateTime.add(frozen.frozen_at, 1, :second)

      {:ok, :retry_due} = FrozenEvents.retry_now(consumer, gathering_id, now)

      assert Repo.get!(FrozenEventRow, frozen.id).next_retry_at == now
    end

    # The bot asks after reading the Event frozen, and it may have resumed
    # since: nothing is left to retry.
    test "answers not_frozen for an Event not frozen for the consumer" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()

      assert FrozenEvents.retry_now(consumer, gathering_id) == {:ok, :not_frozen}
    end

    # One replay of a frozen Event is in flight at a time: its outcome
    # sets the next retry, or goes on with the resume.
    test "leaves the frozen Event as it is while a held stream message of it is replaying" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      {:ok, frozen} = FrozenEvents.freeze(consumer, record!(gathering_id), gathering_id, @error)
      1 = FrozenEvents.retry_due(frozen.next_retry_at)

      answer = FrozenEvents.retry_now(consumer, gathering_id)

      assert {answer, Repo.get!(FrozenEventRow, frozen.id).next_retry_at} ==
               {{:ok, :replay_in_flight}, nil}
    end

    # The consumer asked while a lower Event version of the Event is still
    # ahead of it: replaying the head now would hand it on before that
    # version, so the retry job waits, as for any retry, and the ask stays
    # for when the head is ready.
    test "has the retry job ask for no replay of a head while an outbox row of its Event with a lower version lies past the checkpoint, keeping the ask" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      early = DomainEventsFixture.record_version!(gathering_id, 2)
      _awaited = DomainEventsFixture.record_version!(gathering_id, 1)
      {:ok, :held} = FrozenEvents.hold(consumer, early, gathering_id)
      [%{frozen: frozen}] = FrozenEvents.list(consumer: consumer)
      now = DateTime.add(frozen.frozen_at, 1, :second)
      {:ok, :retry_due} = FrozenEvents.retry_now(consumer, gathering_id, now)

      requested = FrozenEvents.retry_due(now)

      head = Repo.get_by!(ParkedStreamMessageRow, consumer: consumer)
      waiting = Repo.get!(FrozenEventRow, frozen.id)

      assert {requested, head.status, waiting.retry_asked_at} == {0, "open", now}
    end

    # The head is the held stream message with the lowest Event version,
    # whatever its position: the ask replays it first, as the retry job
    # would.
    test "has the retry job ask for the replay of the head with the lowest Event version as a retry asked for, once the consumer reached it" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      early = DomainEventsFixture.record_version!(gathering_id, 2)
      awaited = DomainEventsFixture.record_version!(gathering_id, 1)
      {:ok, :held} = FrozenEvents.hold(consumer, early, gathering_id)
      {:ok, :held} = FrozenEvents.hold(consumer, awaited, gathering_id)
      [%{frozen: frozen}] = FrozenEvents.list(consumer: consumer)
      now = DateTime.add(frozen.frozen_at, 1, :second)
      {:ok, :retry_due} = FrozenEvents.retry_now(consumer, gathering_id, now)

      1 = FrozenEvents.retry_due(now)

      replaying = Repo.get_by!(ParkedStreamMessageRow, consumer: consumer, status: "replaying")

      assert {Position.of(replaying), replaying.replay_requested_by} ==
               {awaited, FrozenEvents.retry_asked_for()}
    end

    # A retry asked for now is no automatic retry: the delay doubles from
    # the automatic retries of the head, so an organizer's repeated Refresh
    # clicks never escalate it. The replay's marker tells it apart in the
    # audit trail.
    test "has the retry job ask for the head's replay as a retry asked for, keeping the retry count" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      head = record!(gathering_id)
      {:ok, frozen} = FrozenEvents.freeze(consumer, head, gathering_id, @error)
      :ok = fail_retries(consumer, head, frozen, 2)
      now = DateTime.utc_now()
      {:ok, :retry_due} = FrozenEvents.retry_now(consumer, gathering_id, now)

      1 = FrozenEvents.retry_due(now)

      replaying = Repo.get_by!(ParkedStreamMessageRow, consumer: consumer)

      assert {replaying.status, replaying.replay_requested_by,
              Repo.get!(FrozenEventRow, frozen.id).retries} ==
               {"replaying", FrozenEvents.retry_asked_for(), 2}
    end

    # Its failed replay does not grow the delay: the next retry is due
    # after the delay the schedule gives the unchanged count, from now,
    # so a Refresh clicked over and over never pushes the retries apart.
    test "sets the next retry from the unchanged retry count once its replay failed" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      head = record!(gathering_id)
      third_retry_delay = 120_000
      {:ok, frozen} = FrozenEvents.freeze(consumer, head, gathering_id, @error)
      :ok = fail_retries(consumer, head, frozen, 2)
      now = DateTime.utc_now()
      {:ok, :retry_due} = FrozenEvents.retry_now(consumer, gathering_id, now)
      1 = FrozenEvents.retry_due(now)

      :ok = ParkedStreamMessages.report_replay(consumer, head, 3, {:failed, @error})

      failed = Repo.get!(FrozenEventRow, frozen.id)

      assert {failed.retries,
              DateTime.diff(failed.next_retry_at, failed.updated_at, :millisecond)} ==
               {2, third_retry_delay}
    end

    # The retry asked for now spent, the schedule goes on: the next
    # automatic retry counts.
    test "counts the automatic retry after its failed replay" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      head = record!(gathering_id)
      {:ok, frozen} = FrozenEvents.freeze(consumer, head, gathering_id, @error)
      :ok = fail_retries(consumer, head, frozen, 4)
      now = DateTime.utc_now()
      {:ok, :retry_due} = FrozenEvents.retry_now(consumer, gathering_id, now)
      1 = FrozenEvents.retry_due(now)
      :ok = ParkedStreamMessages.report_replay(consumer, head, 5, {:failed, @error})
      1 = FrozenEvents.retry_due(Repo.get!(FrozenEventRow, frozen.id).next_retry_at)

      :ok = ParkedStreamMessages.report_replay(consumer, head, 6, {:failed, @error})

      replayed = Repo.get_by!(ParkedStreamMessageRow, consumer: consumer)

      assert {replayed.replay_requested_by, Repo.get!(FrozenEventRow, frozen.id).retries} ==
               {FrozenEvents.automatic_retry(), 5}
    end

    # Its replay cannot be asked for (the head's outbox row deleted by
    # hand): that fails as its replay would, so it counts no automatic
    # retry either, and the schedule gives the unchanged count's delay.
    test "counts no retry when the head's replay cannot be asked for" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      head = record!(gathering_id)
      first_retry_delay = 30_000
      {:ok, frozen} = FrozenEvents.freeze(consumer, head, gathering_id, @error)
      :ok = delete_outbox_row!(head)
      now = DateTime.add(frozen.frozen_at, 1, :second)
      {:ok, :retry_due} = FrozenEvents.retry_now(consumer, gathering_id, now)

      0 = FrozenEvents.retry_due(now)

      failed = Repo.get!(FrozenEventRow, frozen.id)

      assert {failed.retries, DateTime.diff(failed.next_retry_at, now, :millisecond),
              failed.retry_asked_at} == {0, first_retry_delay, nil}
    end

    # A Janus admin replayed the head before the retry job's tick, and
    # that replay failed: its outcome set the next retry, so the ask is
    # spent, and that next retry is an automatic one, counted.
    test "is spent by a Janus admin's replay of the head that failed before the retry job asked for it" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      head = record!(gathering_id)
      {:ok, frozen} = FrozenEvents.freeze(consumer, head, gathering_id, @error)
      now = DateTime.add(frozen.frozen_at, 1, :second)
      {:ok, :retry_due} = FrozenEvents.retry_now(consumer, gathering_id, now)
      {:ok, _replaying} = act(:replay, consumer, head)
      :ok = ParkedStreamMessages.report_replay(consumer, head, 1, {:failed, @error})

      1 = FrozenEvents.retry_due(Repo.get!(FrozenEventRow, frozen.id).next_retry_at)

      replaying = Repo.get_by!(ParkedStreamMessageRow, consumer: consumer)

      assert {replaying.replay_requested_by, Repo.get!(FrozenEventRow, frozen.id).retries} ==
               {FrozenEvents.automatic_retry(), 1}
    end

    # A Janus admin replayed the head before the retry job's tick, and it
    # was handled: the resume goes on without the ask, which no retry is
    # left to spend.
    test "is spent by a Janus admin's replay of the head that was handled before the retry job asked for it" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      head = record!(gathering_id)
      {:ok, frozen} = FrozenEvents.freeze(consumer, head, gathering_id, @error)
      now = DateTime.add(frozen.frozen_at, 1, :second)
      {:ok, :retry_due} = FrozenEvents.retry_now(consumer, gathering_id, now)
      {:ok, _replaying} = act(:replay, consumer, head)

      :ok = ParkedStreamMessages.report_replay(consumer, head, 1, :handled)

      resumed = Repo.get!(FrozenEventRow, frozen.id)

      assert {resumed.status, resumed.retry_asked_at} == {"resumed", nil}
    end

    # The retry job is the one path that asks for replays: it finds the
    # retry due at its next tick.
    test "has the retry job ask for the head's replay at its next tick" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      {:ok, frozen} = FrozenEvents.freeze(consumer, record!(gathering_id), gathering_id, @error)
      now = DateTime.add(frozen.frozen_at, 1, :second)
      {:ok, :retry_due} = FrozenEvents.retry_now(consumer, gathering_id, now)

      _requested = FrozenEvents.retry_due(now)

      assert Repo.get_by!(ParkedStreamMessageRow, consumer: consumer).status == "replaying"
    end
  end

  describe "a crash parked at a held stream message" do
    # One lock order everywhere, the frozen record first, then the
    # consumer's checkpoint, then its crash record, then the parked
    # record, as a freeze and a hold take them: two overlapping bots, one
    # crashing at a held position and the other holding a stream message
    # of the same Event, then never wait on each other in a circle.
    test "locks the frozen record, then the consumer's checkpoint, before it counts the crash" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      head = record!(gathering_id)
      {:ok, _frozen} = FrozenEvents.freeze(consumer, head, gathering_id, @error)
      expected_order = [:frozen_record, :checkpoint, :crash_record]

      queries =
        record_queries(fn -> StreamCrashes.report(consumer, head, "** (RuntimeError) boom") end)

      assert queries
             |> Enum.map(&lock_taken/1)
             |> Enum.reject(&is_nil/1)
             |> Enum.dedup()
             |> Enum.take(3) ==
               expected_order
    end

    # The consumer crashed three times in a row on the replay of the head
    # (a server that kept failing its report, say): parking it opens the
    # head again and drops its replay, so its next retry is set, or
    # nothing would drive the frozen Event again.
    test "keeps it held with the crash, and sets the next retry of its frozen Event when it is the head" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      head = record!(gathering_id)
      crash_error = "** (RuntimeError) the server answered 500"
      park_after_crashes = 3
      second_retry_delay = 60_000
      {:ok, frozen} = FrozenEvents.freeze(consumer, head, gathering_id, @error)
      1 = FrozenEvents.retry_due(frozen.next_retry_at)

      for _crash <- 1..park_after_crashes,
          do: {:ok, _report} = StreamCrashes.report(consumer, head, crash_error)

      parked = Repo.get_by!(ParkedStreamMessageRow, consumer: consumer)
      scheduled = Repo.get!(FrozenEventRow, frozen.id)

      assert {parked.reason, parked.frozen_event_id, parked.status, parked.crashes, parked.error,
              DateTime.diff(scheduled.next_retry_at, parked.parked_at, :millisecond)} ==
               {"held", frozen.id, "open", park_after_crashes, crash_error, second_retry_delay}
    end

    # The head was handled, and the resume asked for the next held stream
    # message's replay; then the consumer read the handled one again (its
    # checkpoint cleared, say) and crashed on it three times in a row. It
    # opens again as the head, but a replay of the frozen Event is in
    # flight: no next retry is set, so only one replay of a frozen Event is
    # ever in flight, and that replay's outcome goes on with the new head.
    test "sets no next retry of its frozen Event while another held stream message of it is replaying" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      handled = record!(gathering_id)
      next = record!(gathering_id)
      crash_error = "** (RuntimeError) the server answered 500"
      park_after_crashes = 3
      {:ok, frozen} = FrozenEvents.freeze(consumer, handled, gathering_id, @error)
      {:ok, :held} = FrozenEvents.hold(consumer, next, gathering_id)
      1 = FrozenEvents.retry_due(frozen.next_retry_at)
      :ok = ParkedStreamMessages.report_replay(consumer, handled, 1, :handled)

      for _crash <- 1..park_after_crashes,
          do: {:ok, _report} = StreamCrashes.report(consumer, handled, crash_error)

      reopened =
        Repo.get_by!(ParkedStreamMessageRow, consumer: consumer, sequence: handled.sequence)

      replaying =
        Repo.get_by!(ParkedStreamMessageRow, consumer: consumer, sequence: next.sequence)

      assert {reopened.reason, reopened.status, replaying.status,
              Repo.get!(FrozenEventRow, frozen.id).next_retry_at} ==
               {"held", "open", "replaying", nil}
    end

    # The consumer reads a held stream message of a resumed Event again
    # (a Janus admin cleared its checkpoint, or a restore brought an older
    # one back) and crashes on it three times in a row: the Event is not
    # frozen any more, so the stream message is parked as any crash is,
    # for a Janus admin to replay or dismiss.
    for action <- [:replay, :dismiss] do
      test "parks it as a crash record once its Event resumed, which a Janus admin can #{action}" do
        consumer = unique_consumer()
        gathering_id = Ecto.UUID.generate()
        head = record!(gathering_id)
        crash_error = "** (RuntimeError) the server answered 500"
        park_after_crashes = 3
        {:ok, frozen} = FrozenEvents.freeze(consumer, head, gathering_id, @error)
        1 = FrozenEvents.retry_due(frozen.next_retry_at)
        :ok = ParkedStreamMessages.report_replay(consumer, head, 1, :handled)

        for _crash <- 1..park_after_crashes,
            do: {:ok, _report} = StreamCrashes.report(consumer, head, crash_error)

        {:ok, _acted} = act(unquote(action), consumer, head)

        parked = Repo.get_by!(ParkedStreamMessageRow, consumer: consumer)

        assert {parked.reason, parked.frozen_event_id, parked.crashes, parked.error} ==
                 {"crash", nil, park_after_crashes, crash_error}
      end
    end
  end

  describe "the outcome handled of a held stream message's replay" do
    # The Event resumes in order: the next held stream message is handed
    # on at once, with no delay, and its retries start over.
    test "asks at once for the replay of the next held stream message, as the resume, its retries starting over" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      head = record!(gathering_id)
      next = record!(gathering_id)
      {:ok, frozen} = FrozenEvents.freeze(consumer, head, gathering_id, @error)
      {:ok, :held} = FrozenEvents.hold(consumer, next, gathering_id)
      1 = FrozenEvents.retry_due(frozen.next_retry_at)

      :ok = ParkedStreamMessages.report_replay(consumer, head, 1, :handled)

      next_record =
        Repo.get_by!(ParkedStreamMessageRow, consumer: consumer, sequence: next.sequence)

      resuming = Repo.get!(FrozenEventRow, frozen.id)

      assert {next_record.status, next_record.replay_requested_by, resuming.status,
              resuming.retries, resuming.next_retry_at} ==
               {"replaying", FrozenEvents.resume(), "frozen", 0, nil}
    end

    # Nothing is held back any more: the consumer handles the Event's next
    # stream messages as any other.
    test "resumes the frozen Event once its last held stream message was handled" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      head = record!(gathering_id)
      {:ok, frozen} = FrozenEvents.freeze(consumer, head, gathering_id, @error)
      1 = FrozenEvents.retry_due(frozen.next_retry_at)

      :ok = ParkedStreamMessages.report_replay(consumer, head, 1, :handled)

      resumed = Repo.get!(FrozenEventRow, frozen.id)

      assert {resumed.status, resumed.resumed_at != nil,
              FrozenEvents.hold(consumer, record!(gathering_id), gathering_id)} ==
               {"resumed", true, {:ok, :not_frozen}}
    end

    test "emits a telemetry event naming the consumer and the Event once it resumed, with how long it was frozen" do
      resumed_event = [:server, :domain_events, :frozen_event, :resumed]
      telemetry_ref = :telemetry_test.attach_event_handlers(self(), [resumed_event])
      on_exit(fn -> :telemetry.detach(telemetry_ref) end)
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      head = record!(gathering_id)
      {:ok, frozen} = FrozenEvents.freeze(consumer, head, gathering_id, @error)
      1 = FrozenEvents.retry_due(frozen.next_retry_at)
      expected_metadata = %{consumer: consumer, event_id: gathering_id}

      :ok = ParkedStreamMessages.report_replay(consumer, head, 1, :handled)

      assert_received {^resumed_event, ^telemetry_ref, %{count: 1, duration: duration},
                       ^expected_metadata}

      assert duration >= 0
    end

    # Retention keeps a held stream message's row, but a Janus admin can delete it
    # by hand: the outcome still settles the head, and the next record
    # waits for its retry, which warns of it, rather than fail the report.
    test "leaves the next held stream message open with its first retry due when its outbox row is gone" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      head = record!(gathering_id)
      next = record!(gathering_id)
      {:ok, frozen} = FrozenEvents.freeze(consumer, head, gathering_id, @error)
      {:ok, :held} = FrozenEvents.hold(consumer, next, gathering_id)
      1 = FrozenEvents.retry_due(frozen.next_retry_at)

      {1, _rows} =
        Repo.delete_all(
          from row in Server.DomainEvents.OutboxRow,
            where: row.transaction_id == ^next.transaction_id and row.sequence == ^next.sequence
        )

      answer = ParkedStreamMessages.report_replay(consumer, head, 1, :handled)

      waiting = Repo.get!(FrozenEventRow, frozen.id)

      next_record =
        Repo.get_by!(ParkedStreamMessageRow, consumer: consumer, sequence: next.sequence)

      assert {answer, next_record.status, waiting.retries,
              DateTime.diff(waiting.next_retry_at, waiting.updated_at, :millisecond)} ==
               {:ok, "open", 0, 30_000}
    end
  end

  describe "the outcome failed of a held stream message's replay" do
    # 30 seconds after the freeze, then each delay doubles: the first
    # retry failed, so the second comes a minute later.
    test "keeps the frozen Event frozen with the error, and sets its next retry twice as far as the last" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      head = record!(gathering_id)

      replay_error =
        "The domain event handler Bot.Notify failed: it did not finish within 15000 ms"

      second_retry_delay = 60_000
      {:ok, frozen} = FrozenEvents.freeze(consumer, head, gathering_id, @error)
      1 = FrozenEvents.retry_due(frozen.next_retry_at)

      :ok = ParkedStreamMessages.report_replay(consumer, head, 1, {:failed, replay_error})

      failed = Repo.get!(FrozenEventRow, frozen.id)

      assert {failed.status, failed.last_error,
              DateTime.diff(failed.next_retry_at, failed.updated_at, :millisecond)} ==
               {"frozen", replay_error, second_retry_delay}
    end

    # The alert's clock runs from the freeze's critical failure, whatever
    # the retries do: a failed retry never moves it.
    test "keeps the instant the freeze became a critical failure" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      head = record!(gathering_id)
      {:ok, frozen} = FrozenEvents.freeze(consumer, head, gathering_id, @error)

      :ok = fail_retries(consumer, head, frozen, 2)

      assert Repo.get!(FrozenEventRow, frozen.id).critical_failure_at == frozen.frozen_at
    end

    # 30 seconds after the freeze, then 1, 2, 4 and 8 minutes, then every
    # 10 minutes for as long as the Event stays frozen: no gap between two
    # retries is longer than 10 minutes and the job's interval, under the
    # 15 minutes within which the Janus admin hears of a lasting freeze.
    for {failed_retry, delay} <- [
          {1, 60_000},
          {2, 120_000},
          {3, 240_000},
          {4, 480_000},
          {5, 600_000},
          {40, 600_000}
        ] do
      test "sets the next retry #{delay} ms after the failure of automatic retry #{failed_retry}" do
        consumer = unique_consumer()
        gathering_id = Ecto.UUID.generate()
        head = record!(gathering_id)
        {:ok, frozen} = FrozenEvents.freeze(consumer, head, gathering_id, @error)
        1 = FrozenEvents.retry_due(frozen.next_retry_at)

        {1, _rows} =
          Repo.update_all(where(FrozenEventRow, id: ^frozen.id),
            set: [retries: unquote(failed_retry)]
          )

        :ok = ParkedStreamMessages.report_replay(consumer, head, 1, {:failed, @error})

        failed = Repo.get!(FrozenEventRow, frozen.id)

        assert DateTime.diff(failed.next_retry_at, failed.updated_at, :millisecond) ==
                 unquote(delay)
      end
    end
  end

  describe "retry_due/2, alerting the Janus admin" do
    # The alert is told by the time the freeze has been a critical
    # failure, whatever the retries did: here no replay failed, the head's
    # first retry still in flight with no outcome.
    test "alerts at the first run once the critical failure lasted alert_after, not one run before" do
      telemetry_ref = attach_alerts()
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      head = record!(gathering_id)
      {:ok, frozen} = FrozenEvents.freeze(consumer, head, gathering_id, @error)
      1 = FrozenEvents.retry_due(frozen.next_retry_at)
      alert_at = DateTime.add(frozen.critical_failure_at, @alert_after, :millisecond)
      just_before = DateTime.add(alert_at, -1, :microsecond)

      _requested = FrozenEvents.retry_due(just_before)
      alerted_before = Repo.get!(FrozenEventRow, frozen.id).alerted_at
      _requested = FrozenEvents.retry_due(alert_at)

      assert {alerted_before, Repo.get!(FrozenEventRow, frozen.id).alerted_at,
              length(alerts(telemetry_ref, consumer))} == {nil, alert_at, 1}
    end

    # The head's replay was sent, claimed by the bot, and got no outcome:
    # the alert comes all the same. While the replay is in flight, the run
    # at alert_after alerts; once it is stuck (the run delayed past
    # alert_after, by the database away, until the replay has been out for
    # the stuck replay timeout), the same run asks for it again, then
    # alerts.
    for {label, run_after_alert, expected_replays} <- [
          {"in flight", 0, 1},
          {"stuck", :timer.minutes(1), 2}
        ] do
      test "alerts while the head's replay sent is #{label}, with no outcome" do
        telemetry_ref = attach_alerts()
        consumer = unique_consumer()
        gathering_id = Ecto.UUID.generate()
        {:ok, frozen} = FrozenEvents.freeze(consumer, record!(gathering_id), gathering_id, @error)
        1 = FrozenEvents.retry_due(frozen.next_retry_at)
        [_claimed] = ParkedStreamMessages.claim_replays(consumer, frozen.next_retry_at)
        alert_at = DateTime.add(frozen.critical_failure_at, @alert_after, :millisecond)
        run_at = DateTime.add(alert_at, unquote(run_after_alert), :millisecond)

        _requested = FrozenEvents.retry_due(run_at)

        assert {Repo.get!(FrozenEventRow, frozen.id).alerted_at,
                length(alerts(telemetry_ref, consumer)),
                Repo.get_by!(ParkedStreamMessageRow, consumer: consumer).replays} ==
                 {run_at, 1, unquote(expected_replays)}
      end
    end

    # The telemetry event to alert on, with how long the freeze has been a
    # critical failure, and the head a Janus admin replays or dismisses.
    test "emits the alert telemetry event with the retries and how long the freeze has been a critical failure, naming the head" do
      telemetry_ref = attach_alerts()
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      head = record!(gathering_id)
      {:ok, frozen} = FrozenEvents.freeze(consumer, head, gathering_id, @error)
      1 = FrozenEvents.retry_due(frozen.next_retry_at)
      alert_at = DateTime.add(frozen.critical_failure_at, @alert_after, :millisecond)

      _requested = FrozenEvents.retry_due(alert_at)

      expected_metadata = %{
        consumer: consumer,
        event_id: gathering_id,
        position: Position.to_string(head),
        type: "RosterChanged",
        envelope_id: Repo.get_by!(ParkedStreamMessageRow, consumer: consumer).envelope_id
      }

      assert alerts(telemetry_ref, consumer) == [
               {%{count: 1, retries: 1, critical_failure_duration: @alert_after},
                expected_metadata}
             ]
    end

    # Failed retries neither bring the alert forward nor repeat it: the
    # frozen record counts 9 retries already and the one due 30 seconds
    # into the freeze fails, yet the alert comes at alert_after, once, and
    # the retries after it fail without another.
    test "alerts once at alert_after however many retries failed, and no later run alerts again" do
      telemetry_ref = attach_alerts()
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      head = record!(gathering_id)
      retries_before = 9
      {:ok, frozen} = FrozenEvents.freeze(consumer, head, gathering_id, @error)

      {1, _rows} =
        Repo.update_all(from(row in FrozenEventRow, where: row.id == ^frozen.id),
          set: [retries: retries_before]
        )

      :ok = fail_retries(consumer, head, frozen, 1)
      alert_at = DateTime.add(frozen.critical_failure_at, @alert_after, :millisecond)
      just_before = DateTime.add(alert_at, -1, :microsecond)

      _requested = FrozenEvents.retry_due(just_before)
      alerted_before = Repo.get!(FrozenEventRow, frozen.id).alerted_at
      _requested = FrozenEvents.retry_due(alert_at)
      :ok = fail_retries(consumer, head, frozen, 2, 2)

      assert {alerted_before, Repo.get!(FrozenEventRow, frozen.id).alerted_at,
              length(alerts(telemetry_ref, consumer))} == {nil, alert_at, 1}
    end

    # An organizer's Refresh asks for a retry now each time: those retries,
    # failed or not, never bring the alert forward.
    test "leaves the alert at alert_after however often a retry is asked for now" do
      telemetry_ref = attach_alerts()
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      head = record!(gathering_id)
      {:ok, frozen} = FrozenEvents.freeze(consumer, head, gathering_id, @error)
      :ok = fail_retries_asked_for(consumer, gathering_id, head, 3, frozen.frozen_at)
      alert_at = DateTime.add(frozen.critical_failure_at, @alert_after, :millisecond)
      just_before = DateTime.add(alert_at, -1, :microsecond)

      _requested = FrozenEvents.retry_due(just_before)
      alerted_before = Repo.get!(FrozenEventRow, frozen.id).alerted_at
      _requested = FrozenEvents.retry_due(alert_at)

      assert {alerted_before, Repo.get!(FrozenEventRow, frozen.id).alerted_at,
              length(alerts(telemetry_ref, consumer))} == {nil, alert_at, 1}
    end

    # Held back for order, nothing failed: however long the consumer takes
    # to reach the lower versions, nobody is alerted.
    test "never alerts an Event frozen for order" do
      telemetry_ref = attach_alerts()
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      early = DomainEventsFixture.record_version!(gathering_id, 2)
      _awaited = DomainEventsFixture.record_version!(gathering_id, 1)
      {:ok, :held} = FrozenEvents.hold(consumer, early, gathering_id)
      [%{frozen: frozen}] = FrozenEvents.list(consumer: consumer)
      a_day_later = DateTime.add(frozen.frozen_at, 1, :day)

      _requested = FrozenEvents.retry_due(a_day_later)

      assert {alerts(telemetry_ref, consumer), Repo.get!(FrozenEventRow, frozen.id).alerted_at} ==
               {[], nil}
    end

    # Its clock starts once a replay of it fails, not at the freeze for
    # order: the replay fails 5 minutes after the freeze, and just before
    # alert_after past the failure, which is past alert_after since the
    # freeze, nobody is alerted yet.
    test "alerts an Event frozen for order alert_after once its replay failed" do
      telemetry_ref = attach_alerts()
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      early = DomainEventsFixture.record_version!(gathering_id, 2)
      awaited = DomainEventsFixture.record_version!(gathering_id, 1)
      failed_after_freeze = :timer.minutes(5)
      {:ok, :held} = FrozenEvents.hold(consumer, early, gathering_id)
      {:ok, :held} = FrozenEvents.hold(consumer, awaited, gathering_id)
      [%{frozen: frozen}] = FrozenEvents.list(consumer: consumer)
      1 = FrozenEvents.retry_due(frozen.frozen_at)
      failed_at = DateTime.add(frozen.frozen_at, failed_after_freeze, :millisecond)

      :ok =
        ParkedStreamMessages.report_replay(consumer, awaited, 1, {:failed, @error},
          now: failed_at
        )

      alert_at = DateTime.add(failed_at, @alert_after, :millisecond)
      just_before = DateTime.add(alert_at, -1, :microsecond)

      _requested = FrozenEvents.retry_due(just_before)
      alerted_before = Repo.get!(FrozenEventRow, frozen.id).alerted_at
      _requested = FrozenEvents.retry_due(alert_at)

      assert {alerted_before, Repo.get!(FrozenEventRow, frozen.id).alerted_at,
              length(alerts(telemetry_ref, consumer))} == {nil, alert_at, 1}
    end

    # Its last held stream message dismissed, the Event resumed: the record
    # stays for the audit trail, and is never alerted.
    test "never alerts a resumed Event" do
      telemetry_ref = attach_alerts()
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      head = record!(gathering_id)
      {:ok, frozen} = FrozenEvents.freeze(consumer, head, gathering_id, @error)
      {:ok, _dismissed} = ParkedStreamMessages.dismiss(consumer, head, @janus_admin, @reason)
      a_day_later = DateTime.add(frozen.frozen_at, 1, :day)

      _requested = FrozenEvents.retry_due(a_day_later)

      assert {alerts(telemetry_ref, consumer), Repo.get!(FrozenEventRow, frozen.id).alerted_at} ==
               {[], nil}
    end

    # Frozen again once it resumed, the Event has a new frozen record, with
    # its own clock and its own alert.
    test "alerts an Event frozen again after it resumed on its new frozen record" do
      telemetry_ref = attach_alerts()
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      first_head = record!(gathering_id)
      second_head = record!(gathering_id)
      {:ok, first} = FrozenEvents.freeze(consumer, first_head, gathering_id, @error)

      {:ok, _dismissed} =
        ParkedStreamMessages.dismiss(consumer, first_head, @janus_admin, @reason)

      {:ok, second} = FrozenEvents.freeze(consumer, second_head, gathering_id, @error)
      alert_at = DateTime.add(second.critical_failure_at, @alert_after, :millisecond)

      _requested = FrozenEvents.retry_due(alert_at)

      assert {second.id != first.id, Repo.get!(FrozenEventRow, first.id).alerted_at,
              Repo.get!(FrozenEventRow, second.id).alerted_at,
              length(alerts(telemetry_ref, consumer))} == {true, nil, alert_at, 1}
    end
  end

  describe "retry_due/2, alerting the Janus admin, in the log" do
    # What a Janus admin needs to act: which Event, since when, the head
    # they replay or dismiss, why it fails, and the commands.
    test "logs an error naming the frozen Event, how long it has been a critical failure, its head and the last error, with the commands" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      head = record!(gathering_id)
      token = Position.to_string(head)
      replay_error = "The domain event handler Bot.Notify failed: it returned :error"
      {:ok, frozen} = FrozenEvents.freeze(consumer, head, gathering_id, @error)
      :ok = fail_retries(consumer, head, frozen, 1)
      1 = FrozenEvents.retry_due(Repo.get!(FrozenEventRow, frozen.id).next_retry_at)
      :ok = ParkedStreamMessages.report_replay(consumer, head, 2, {:failed, replay_error})
      alert_at = DateTime.add(frozen.critical_failure_at, @alert_after, :millisecond)
      held = Repo.get_by!(ParkedStreamMessageRow, consumer: consumer)

      # Two retries failed, and the run that alerts asks for a third first.
      expected_line =
        "[error] Event #{gathering_id} is frozen for consumer #{consumer} since " <>
          "#{DateTime.to_iso8601(frozen.frozen_at)}, after a critical failure since " <>
          "#{DateTime.to_iso8601(frozen.critical_failure_at)} (10 minutes): the consumer " <>
          "holds back the Event's stream messages behind its head, the held stream message " <>
          "at position #{token} (RosterChanged, envelope ID #{held.envelope_id}), whose " <>
          "replay failed; last error: #{replay_error}. 3 automatic retries so far, " <>
          "and they go on, at most 10 minutes apart."

      expected_commands = [
        ~s|bin/server eval 'Server.Release.frozen_events("#{consumer}")'|,
        ~s|bin/server eval 'Server.Release.replay_parked_stream_message("#{consumer}", "#{token}", "<Janus admin>")'|,
        ~s|bin/server eval 'Server.Release.dismiss_parked_stream_message("#{consumer}", "#{token}", "<Janus admin>", "<reason>")'|
      ]

      log = capture_log(fn -> _requested = FrozenEvents.retry_due(alert_at) end)

      assert {log =~ expected_line, Enum.reject(expected_commands, &(log =~ &1))} == {true, []}
    end

    # The alert of a freeze whose first retry is in flight counts one.
    test "counts one automatic retry in the singular" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      {:ok, frozen} = FrozenEvents.freeze(consumer, record!(gathering_id), gathering_id, @error)
      1 = FrozenEvents.retry_due(frozen.next_retry_at)
      alert_at = DateTime.add(frozen.critical_failure_at, @alert_after, :millisecond)

      expected_text =
        ". 1 automatic retry so far, and the retries go on, at most 10 minutes apart."

      log = capture_log(fn -> _requested = FrozenEvents.retry_due(alert_at) end)

      assert log =~ expected_text
    end

    # A frozen record left with no open held stream message (its held
    # records deleted by hand) and no failed replay has no error to name.
    test "says no error was recorded when it has none" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      {:ok, frozen} = FrozenEvents.freeze(consumer, record!(gathering_id), gathering_id, @error)

      {1, _rows} =
        Repo.delete_all(
          from parked in ParkedStreamMessageRow, where: parked.consumer == ^consumer
        )

      alert_at = DateTime.add(frozen.critical_failure_at, @alert_after, :millisecond)
      expected_text = "behind its head, none open; last error: none recorded. "

      log = capture_log(fn -> _requested = FrozenEvents.retry_due(alert_at) end)

      assert log =~ expected_text
    end

    # A lagging overlapping bot held a stream message below the one whose
    # replays failed, which is the head now: the alert names the one that
    # failed too, which the last error is about.
    test "names the held stream message whose replay failed when it is not the head" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      below = record!(gathering_id)
      failing = record!(gathering_id)
      {:ok, frozen} = FrozenEvents.freeze(consumer, failing, gathering_id, @error)
      :ok = fail_retries(consumer, failing, frozen, 1)
      {:ok, :held} = FrozenEvents.hold(consumer, below, gathering_id)
      alert_at = DateTime.add(frozen.critical_failure_at, @alert_after, :millisecond)

      failed =
        Repo.get_by!(ParkedStreamMessageRow, consumer: consumer, sequence: failing.sequence)

      expected_text =
        "; the replay that failed was of the held stream message at position " <>
          "#{Position.to_string(failing)} (RosterChanged, envelope ID #{failed.envelope_id})" <>
          "; last error: #{@error}."

      log = capture_log(fn -> _requested = FrozenEvents.retry_due(alert_at) end)

      assert log =~ expected_text
    end
  end

  describe "the outcome failed of a held stream message's replay, before alert_after" do
    # Failed retries alone never alert, however many: the frozen record
    # counts 9 retries already, and the one due 30 seconds into the freeze
    # fails, long before alert_after.
    test "alerts nobody, however many retries failed" do
      telemetry_ref = attach_alerts()
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      head = record!(gathering_id)
      retries_before = 9
      {:ok, frozen} = FrozenEvents.freeze(consumer, head, gathering_id, @error)

      {1, _rows} =
        Repo.update_all(from(row in FrozenEventRow, where: row.id == ^frozen.id),
          set: [retries: retries_before]
        )

      :ok = fail_retries(consumer, head, frozen, 1)

      assert {alerts(telemetry_ref, consumer), Repo.get!(FrozenEventRow, frozen.id).alerted_at} ==
               {[], nil}
    end
  end

  describe "a Janus admin's replay or dismissal of a held stream message behind the head" do
    # Only the head is ever replayed or dismissed: the others wait in
    # position order, so the Event's domain events are handled in order.
    for action <- [:replay, :dismiss] do
      test "#{action} is refused, naming the head's position" do
        consumer = unique_consumer()
        gathering_id = Ecto.UUID.generate()
        head = record!(gathering_id)
        behind = record!(gathering_id)
        {:ok, _frozen} = FrozenEvents.freeze(consumer, head, gathering_id, @error)
        {:ok, :held} = FrozenEvents.hold(consumer, behind, gathering_id)

        refusal = act(unquote(action), consumer, behind)

        assert {refusal,
                Repo.get_by!(ParkedStreamMessageRow,
                  consumer: consumer,
                  sequence: behind.sequence
                ).status} ==
                 {{:error, {:not_head, head}}, "open"}
      end
    end
  end

  describe "a Janus admin's replay or dismissal of a closed held stream message" do
    # A repeated dismissal of a head closed already, while the next held
    # stream message is the head now: the Janus admin hears it is closed,
    # not that another one must go first.
    for action <- [:replay, :dismiss] do
      test "#{action} is refused as closed, though another held stream message is the head now" do
        consumer = unique_consumer()
        gathering_id = Ecto.UUID.generate()
        head = record!(gathering_id)
        next = record!(gathering_id)
        {:ok, _frozen} = FrozenEvents.freeze(consumer, head, gathering_id, @error)
        {:ok, :held} = FrozenEvents.hold(consumer, next, gathering_id)
        {:ok, _dismissed} = ParkedStreamMessages.dismiss(consumer, head, @janus_admin, @reason)

        assert act(unquote(action), consumer, head) == {:error, {:closed, "dismissed"}}
      end
    end

    # A frozen Event whose held stream messages were all closed outside
    # the resume (by hand in the database, say) has no head: the Janus
    # admin hears the one they name is closed.
    test "is refused as closed when its frozen Event has no head" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      head = record!(gathering_id)
      {:ok, frozen} = FrozenEvents.freeze(consumer, head, gathering_id, @error)

      {1, _rows} =
        Repo.update_all(where(ParkedStreamMessageRow, frozen_event_id: ^frozen.id),
          set: [status: "dismissed", closed_at: DateTime.utc_now()]
        )

      assert act(:replay, consumer, head) == {:error, {:closed, "dismissed"}}
    end
  end

  describe "a Janus admin's dismissal racing a hold of the same stream message" do
    # The dismissal reads which frozen Event the stream message is held
    # for before it locks that frozen record. A lagging overlapping bot's
    # hold can tie it to the Event's new frozen record in between, where it
    # is the head: the dismissal reads it again once it holds the lock, and
    # goes on with that frozen Event's resume.
    test "reads the stream message again once it locked the frozen record, and goes on with the resume of the one it is held for now" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      raced = record!(gathering_id)
      {:ok, _first} = FrozenEvents.freeze(consumer, raced, gathering_id, @error)
      {:ok, _dismissed} = ParkedStreamMessages.dismiss(consumer, raced, @janus_admin, @reason)
      next = record!(gathering_id)
      {:ok, second} = FrozenEvents.freeze(consumer, next, gathering_id, @error)

      held_again = fn ->
        {1, _rows} =
          Repo.update_all(
            from(parked in ParkedStreamMessageRow,
              where: parked.consumer == ^consumer and parked.sequence == ^raced.sequence
            ),
            set: [frozen_event_id: second.id, status: "open", closed_at: nil]
          )
      end

      run_after_query(~s|SELECT p0."frozen_event_id"|, 1, held_again)

      {:ok, _dismissed} = ParkedStreamMessages.dismiss(consumer, raced, @janus_admin, @reason)

      next_record =
        Repo.get_by!(ParkedStreamMessageRow, consumer: consumer, sequence: next.sequence)

      assert {next_record.status, next_record.replay_requested_by} ==
               {"replaying", FrozenEvents.resume()}
    end
  end

  describe "a Janus admin's dismissal racing a hold of a crash record" do
    # The dismissal found the stream message held for no frozen Event, so
    # it locked none; a lagging overlapping bot's hold then ties it to the
    # Event's frozen record, where it is the head, before the dismissal
    # locks it. The dismissal starts over, locking that frozen record
    # first, and goes on with its resume.
    test "starts over once it finds the stream message it locked held for a frozen Event, and goes on with its resume" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      raced = record!(gathering_id)
      _parked = ParkedStreamMessages.park(consumer, raced, "** (RuntimeError) boom", 3)
      next = record!(gathering_id)
      {:ok, frozen} = FrozenEvents.freeze(consumer, next, gathering_id, @error)

      held_now = fn ->
        {1, _rows} =
          Repo.update_all(
            from(parked in ParkedStreamMessageRow,
              where: parked.consumer == ^consumer and parked.sequence == ^raced.sequence
            ),
            set: [reason: "held", frozen_event_id: frozen.id, crashes: nil, error: nil]
          )
      end

      # After the read again that lock_of_held makes once it found nothing
      # to lock, and from then on, as a committed hold stays.
      run_after_query(~s|SELECT p0."frozen_event_id"|, 2, held_now, :again)

      {:ok, _dismissed} = ParkedStreamMessages.dismiss(consumer, raced, @janus_admin, @reason)

      next_record =
        Repo.get_by!(ParkedStreamMessageRow, consumer: consumer, sequence: next.sequence)

      assert {next_record.status, next_record.replay_requested_by} ==
               {"replaying", FrozenEvents.resume()}
    end
  end

  describe "a Janus admin's dismissal of a frozen Event's head" do
    # Nothing is deleted, and the Event resumes as after a handled replay:
    # the next handlers redraw it from current state.
    test "asks at once for the replay of the next held stream message, as the resume" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      head = record!(gathering_id)
      next = record!(gathering_id)
      {:ok, _frozen} = FrozenEvents.freeze(consumer, head, gathering_id, @error)
      {:ok, :held} = FrozenEvents.hold(consumer, next, gathering_id)

      {:ok, _dismissed} = ParkedStreamMessages.dismiss(consumer, head, @janus_admin, @reason)

      next_record =
        Repo.get_by!(ParkedStreamMessageRow, consumer: consumer, sequence: next.sequence)

      assert {next_record.status, next_record.replay_requested_by} ==
               {"replaying", FrozenEvents.resume()}
    end

    # A lagging overlapping bot holds a stream message of the Event below
    # the one replaying, which becomes the head: once it closes, the replay
    # in flight is left to its outcome, which goes on with the resume.
    test "asks for no replay when the next held stream message is replaying already" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      below = record!(gathering_id)
      failed = record!(gathering_id)
      {:ok, frozen} = FrozenEvents.freeze(consumer, failed, gathering_id, @error)
      1 = FrozenEvents.retry_due(frozen.next_retry_at)
      {:ok, :held} = FrozenEvents.hold(consumer, below, gathering_id)

      answer = ParkedStreamMessages.dismiss(consumer, below, @janus_admin, @reason)

      replaying =
        Repo.get_by!(ParkedStreamMessageRow, consumer: consumer, sequence: failed.sequence)

      assert {elem(answer, 0), replaying.status, replaying.replays, replaying.replay_requested_by,
              Repo.get!(FrozenEventRow, frozen.id).status} ==
               {:ok, "replaying", 1, FrozenEvents.automatic_retry(), "frozen"}
    end

    test "resumes the frozen Event when its head was the last held stream message" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      head = record!(gathering_id)
      {:ok, frozen} = FrozenEvents.freeze(consumer, head, gathering_id, @error)

      {:ok, _dismissed} = ParkedStreamMessages.dismiss(consumer, head, @janus_admin, @reason)

      assert Repo.get!(FrozenEventRow, frozen.id).status == "resumed"
    end
  end

  describe "a Janus admin's replay of a frozen Event's head" do
    # Once the cause is fixed, the Janus admin need not wait for the next
    # retry: their replay's outcome resumes the Event as the retry's would.
    test "resumes the frozen Event once handled, as an automatic retry's would" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      head = record!(gathering_id)
      {:ok, frozen} = FrozenEvents.freeze(consumer, head, gathering_id, @error)
      {:ok, replaying} = ParkedStreamMessages.replay(consumer, head, @janus_admin)

      :ok = ParkedStreamMessages.report_replay(consumer, head, replaying.replays, :handled)

      assert Repo.get!(FrozenEventRow, frozen.id).status == "resumed"
    end
  end

  # Records one RosterChanged about the Event `gathering_id` in the outbox
  # and returns its position.
  defp record!(gathering_id) do
    event = WireEvent.new("RosterChanged", %{"event_id" => gathering_id})

    {:ok, [published]} =
      Repo.transact(fn -> {:ok, Outbox.append(Server.DomainEventsFixture.versioned([event]))} end)

    Position.of(published)
  end

  # Deletes the outbox row at `position`, as a Janus admin could by hand.
  defp delete_outbox_row!(position) do
    {1, _rows} =
      Repo.delete_all(
        from row in Server.DomainEvents.OutboxRow,
          where:
            row.transaction_id == ^position.transaction_id and row.sequence == ^position.sequence
      )

    :ok
  end

  defp act(:replay, consumer, position),
    do: ParkedStreamMessages.replay(consumer, position, @janus_admin)

  defp act(:dismiss, consumer, position),
    do: ParkedStreamMessages.dismiss(consumer, position, @janus_admin, @reason)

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

  # Asks for `count` retries of the head at `head` of `frozen`, each due
  # when asked, and reports each failed at the instant it was asked for,
  # so the retries follow the schedule from the freeze.
  defp fail_retries(consumer, head, frozen, count, first_replay \\ 1) do
    for replay <- first_replay..(first_replay + count - 1) do
      due_at = Repo.get!(FrozenEventRow, frozen.id).next_retry_at
      1 = FrozenEvents.retry_due(due_at)

      :ok =
        ParkedStreamMessages.report_replay(consumer, head, replay, {:failed, @error}, now: due_at)
    end

    :ok
  end

  # Asks for `count` retries of the head at `head` now, as an organizer's
  # Refresh does, a minute apart from `first_asked_at` on, each replayed
  # at once and reported failed at the instant it was asked for.
  defp fail_retries_asked_for(consumer, gathering_id, head, count, first_asked_at) do
    for replay <- 1..count do
      now = DateTime.add(first_asked_at, replay - 1, :minute)
      {:ok, :retry_due} = FrozenEvents.retry_now(consumer, gathering_id, now)
      1 = FrozenEvents.retry_due(now)

      :ok =
        ParkedStreamMessages.report_replay(consumer, head, replay, {:failed, @error}, now: now)
    end

    :ok
  end

  # Each test freezes under a consumer name of its own, so async tests
  # never wait on each other's rows.
  defp unique_consumer, do: "consumer_#{System.unique_integer([:positive])}"

  # Runs `change` in the test's process and so in its transaction, right
  # after the `nth` query of the test's process whose SQL starts with
  # `prefix`: a change another transaction commits between two queries.
  # `:again` runs it after each later one too, so that a rollback of the
  # transaction that ran it, which a committed change survives, does not
  # undo it for the queries that come after.
  defp run_after_query(prefix, nth, change, repeat \\ :once) do
    test_process = self()
    handler_id = {:run_after_query, test_process}
    seen = :counters.new(1, [])

    :ok =
      :telemetry.attach(
        handler_id,
        [:server, :repo, :query],
        fn _event, _measurements, metadata, _config ->
          if self() == test_process and String.starts_with?(metadata.query, prefix),
            do: run_at_count(seen, nth, repeat, handler_id, change)
        end,
        nil
      )

    on_exit(fn -> :telemetry.detach(handler_id) end)
  end

  defp run_at_count(seen, nth, repeat, handler_id, change) do
    :counters.add(seen, 1, 1)

    case {:counters.get(seen, 1), repeat} do
      {^nth, :once} ->
        :telemetry.detach(handler_id)
        change.()

      {count, :again} when count >= nth ->
        change.()

      _before ->
        :ok
    end
  end

  # The SQL of every query `fun` runs in the test's process, in order.
  defp record_queries(fun) do
    test_process = self()
    handler_id = {:record_queries, test_process}

    :ok =
      :telemetry.attach(
        handler_id,
        [:server, :repo, :query],
        fn _event, _measurements, metadata, _config ->
          if self() == test_process, do: send(test_process, {:query, metadata.query})
        end,
        nil
      )

    try do
      _result = fun.()
    after
      :telemetry.detach(handler_id)
    end

    collect_queries([])
  end

  defp collect_queries(queries) do
    receive do
      {:query, query} -> collect_queries([query | queries])
    after
      0 -> Enum.reverse(queries)
    end
  end

  # Which row a query locks or writes first, of the ones a crash report and
  # a freeze or a hold take in turn, or nil for any other query.
  defp lock_taken(query) do
    Enum.find_value(locks(), fn {lock, pattern} -> if query =~ pattern, do: lock end)
  end

  defp locks do
    [
      frozen_record: ~r/FROM "domain_events"\."frozen_events".*FOR UPDATE/s,
      checkpoint: ~r/pg_advisory_xact_lock|"domain_events"\."consumer_positions"/,
      crash_record: ~r/domain_events"?\."?stream_crashes/,
      parked_record:
        ~r/INSERT INTO "domain_events"\."parked_stream_messages"|"domain_events"\."parked_stream_messages".*FOR UPDATE/s
    ]
  end
end
