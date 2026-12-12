defmodule Server.DomainEvents.FrozenEventsConcurrencyTest do
  # A hold and the outcome of a frozen Event's last replay must each commit
  # on a connection of their own, as in production, so this test runs
  # outside the SQL sandbox, against real Postgres, and deletes what it
  # stored. Not async: the sandbox mode is global while it runs, and ExUnit
  # runs sync tests after async ones.
  use ExUnit.Case, async: false

  # Freezing and resuming log, which these tests do not check.
  @moduletag :capture_log

  import Ecto.Query

  alias Ecto.Adapters.SQL.Sandbox

  alias Server.DomainEvents.{
    FrozenEventRow,
    FrozenEvents,
    Outbox,
    ParkedStreamMessageRow,
    ParkedStreamMessages,
    Position,
    StreamCrashes
  }

  alias Server.DomainEventsFixture.WireEvent
  alias Server.Repo

  @error "The domain event handler Bot.Notify failed on RosterChanged: it returned :error"

  @alert_after Application.compile_env!(:janus_server, [FrozenEvents, :alert_after])

  setup do
    Sandbox.mode(Repo, :auto)
    on_exit(fn -> Sandbox.mode(Repo, :manual) end)
  end

  # Both lock the frozen record first: the outcome that took it resumes
  # the Event, and the hold waiting for it then finds the Event resumed.
  test "a hold that waits for the last replay's outcome finds the Event resumed, and holds nothing" do
    %{consumer: consumer, gathering_id: gathering_id, head: head, frozen: frozen} = frozen!()
    later = record!(gathering_id)

    outcome =
      Task.async(fn ->
        pause_once_locked()
        ParkedStreamMessages.report_replay(consumer, head, 1, :handled)
      end)

    assert_receive {:locked, outcome_pid}, 5_000
    hold = Task.async(fn -> FrozenEvents.hold(consumer, later, gathering_id) end)
    :ok = wait_until_a_lock_is_waited_for()
    send(outcome_pid, :go)

    held =
      Repo.all(
        from parked in ParkedStreamMessageRow,
          where: parked.consumer == ^consumer and parked.sequence == ^later.sequence
      )

    assert {Task.await(outcome), Task.await(hold), held,
            Repo.get!(FrozenEventRow, frozen.id).status} ==
             {:ok, {:ok, :not_frozen}, [], "resumed"}
  end

  # The hold that took the frozen record first lands before the outcome
  # waiting for it, which then hands on the stream message it held next.
  test "a hold the last replay's outcome waits for is replayed next, and the Event stays frozen" do
    %{consumer: consumer, gathering_id: gathering_id, head: head, frozen: frozen} = frozen!()
    later = record!(gathering_id)

    hold =
      Task.async(fn ->
        pause_once_locked()
        FrozenEvents.hold(consumer, later, gathering_id)
      end)

    assert_receive {:locked, hold_pid}, 5_000

    outcome =
      Task.async(fn -> ParkedStreamMessages.report_replay(consumer, head, 1, :handled) end)

    :ok = wait_until_a_lock_is_waited_for()
    send(hold_pid, :go)

    {hold_answer, outcome_answer} = {Task.await(hold), Task.await(outcome)}
    next = Repo.get_by!(ParkedStreamMessageRow, consumer: consumer, sequence: later.sequence)

    assert {hold_answer, outcome_answer, next.status, next.replay_requested_by,
            Repo.get!(FrozenEventRow, frozen.id).status} ==
             {{:ok, :held}, :ok, "replaying", FrozenEvents.resume(), "frozen"}
  end

  # The third crash at a held stream message and a hold of a later one of
  # the same Event take their locks in one order, the frozen record first:
  # the report waits for the hold, rather than hold the crash record the
  # hold's checkpoint save needs while it waits for the frozen record,
  # which Postgres would abort as a deadlock. The hold saved the checkpoint
  # past the crashes, which clears their count, so the report counts one.
  test "a third crash at a held stream message waits for a hold of the same Event, and counts afresh" do
    %{consumer: consumer, gathering_id: gathering_id, head: head} = frozen!()
    later = record!(gathering_id)
    crash_error = "** (RuntimeError) boom"

    for _crash <- 1..2,
        do: {:ok, %{parked: false}} = StreamCrashes.report(consumer, head, crash_error)

    hold =
      Task.async(fn ->
        pause_once_locked()
        FrozenEvents.hold(consumer, later, gathering_id)
      end)

    assert_receive {:locked, hold_pid}, 5_000
    report = Task.async(fn -> StreamCrashes.report(consumer, head, crash_error) end)
    :ok = wait_until_a_lock_is_waited_for()
    send(hold_pid, :go)

    assert {Task.await(hold), Task.await(report)} ==
             {{:ok, :held}, {:ok, %{crashes: 1, parked: false}}}
  end

  # A consumer with no checkpoint row yet: the crash report that parks a
  # stream message has counted the crash, so it holds the crash record,
  # when the first freeze, on a connection of its own, saves the
  # checkpoint and goes to clear the crashes it passed. The checkpoint's
  # lock, which does not need its row, makes the freeze wait for the
  # report, rather than both wait on each other over the checkpoint row
  # the report then saves, which Postgres would abort as a deadlock.
  test "a first freeze waits for a crash report that parks, though the consumer has no checkpoint" do
    consumer = "consumer_#{System.unique_integer([:positive])}"
    gathering_id = Ecto.UUID.generate()
    on_exit(fn -> delete_stored(consumer, gathering_id) end)
    crashed = record!(gathering_id)
    failed = record!(gathering_id)
    crash_error = "** (RuntimeError) boom"
    park_after_crashes = 3

    for _crash <- 1..(park_after_crashes - 1),
        do: {:ok, %{parked: false}} = StreamCrashes.report(consumer, crashed, crash_error)

    report =
      Task.async(fn ->
        pause_once_after(~r/INSERT INTO domain_events\.stream_crashes/)
        outcome_of(fn -> StreamCrashes.report(consumer, crashed, crash_error) end)
      end)

    assert_receive {:locked, report_pid}, 5_000

    freeze =
      Task.async(fn ->
        outcome_of(fn -> FrozenEvents.freeze(consumer, failed, gathering_id, @error) end)
      end)

    :ok = wait_until_a_lock_is_waited_for()
    send(report_pid, :go)

    assert {Task.await(report), Task.await(freeze)} ==
             {{:ok, %{crashes: park_after_crashes, parked: true}}, :frozen}
  end

  # Two server nodes run the retry job at once: the first locks the
  # frozen record to alert it, and the second, which found it not alerted
  # either, waits for that lock, then finds it alerted, and alerts nothing
  # more.
  test "two retry jobs at once alert the Janus admin once" do
    alert_event = [:server, :domain_events, :frozen_event, :alert]
    telemetry_ref = :telemetry_test.attach_event_handlers(self(), [alert_event])
    on_exit(fn -> :telemetry.detach(telemetry_ref) end)
    consumer = "consumer_#{System.unique_integer([:positive])}"
    gathering_id = Ecto.UUID.generate()
    on_exit(fn -> delete_stored(consumer, gathering_id) end)
    {:ok, frozen} = FrozenEvents.freeze(consumer, record!(gathering_id), gathering_id, @error)
    alert_at = DateTime.add(frozen.critical_failure_at, @alert_after, :millisecond)

    first =
      Task.async(fn ->
        pause_once_after(~r/"alerted_at" IS NULL.*"id" = \$/s)
        FrozenEvents.retry_due(alert_at)
      end)

    assert_receive {:locked, first_pid}, 5_000
    second = Task.async(fn -> FrozenEvents.retry_due(alert_at) end)
    :ok = wait_until_a_lock_is_waited_for()
    send(first_pid, :go)
    _requested = Task.await(first)
    _requested = Task.await(second)

    assert alerts(telemetry_ref, consumer) == 1
  end

  # A transaction left open on one frozen record (a console session, say)
  # makes the retry job wait for its lock: that wait gives up after a few
  # seconds, as one frozen Event's failure, logged, so the run goes on to
  # retry and alert the frozen Events after it, rather than end as with
  # the database away.
  test "retries and alerts the other frozen Events while another transaction holds one frozen record locked" do
    alert_event = [:server, :domain_events, :frozen_event, :alert]
    telemetry_ref = :telemetry_test.attach_event_handlers(self(), [alert_event])
    on_exit(fn -> :telemetry.detach(telemetry_ref) end)
    consumer = "consumer_#{System.unique_integer([:positive])}"
    held_id = Ecto.UUID.generate()
    other_id = Ecto.UUID.generate()
    on_exit(fn -> delete_stored(consumer, held_id) end)
    on_exit(fn -> delete_stored(consumer, other_id) end)
    {:ok, held} = FrozenEvents.freeze(consumer, record!(held_id), held_id, @error)
    {:ok, other} = FrozenEvents.freeze(consumer, record!(other_id), other_id, @error)
    alert_at = DateTime.add(other.critical_failure_at, @alert_after, :millisecond)
    test_process = self()

    holder =
      Task.async(fn ->
        Repo.transact(fn ->
          _locked =
            Repo.one!(
              from frozen in FrozenEventRow, where: frozen.id == ^held.id, lock: "FOR UPDATE"
            )

          send(test_process, :locked)

          receive do
            :go -> {:ok, :released}
          end
        end)
      end)

    assert_receive :locked, 5_000
    requested = FrozenEvents.retry_due(alert_at)
    send(holder.pid, :go)
    {:ok, :released} = Task.await(holder)

    assert {requested, Repo.get!(FrozenEventRow, held.id).alerted_at,
            Repo.get!(FrozenEventRow, other.id).alerted_at, alerts(telemetry_ref, consumer)} ==
             {1, nil, alert_at, 1}
  end

  # A frozen Event whose head's retry is replaying, the replay number 1:
  # its outcome handled is the last, with nothing else held back.
  defp frozen! do
    consumer = "consumer_#{System.unique_integer([:positive])}"
    gathering_id = Ecto.UUID.generate()
    on_exit(fn -> delete_stored(consumer, gathering_id) end)
    head = record!(gathering_id)
    {:ok, frozen} = FrozenEvents.freeze(consumer, head, gathering_id, @error)
    1 = FrozenEvents.retry_due(frozen.next_retry_at)
    %{consumer: consumer, gathering_id: gathering_id, head: head, frozen: frozen}
  end

  # How many alerts the test received for `consumer`.
  defp alerts(telemetry_ref, consumer, count \\ 0) do
    receive do
      {[:server, :domain_events, :frozen_event, :alert], ^telemetry_ref, _measurements,
       %{consumer: ^consumer}} ->
        alerts(telemetry_ref, consumer, count + 1)
    after
      0 -> count
    end
  end

  # Once the calling process locked a frozen record, it tells the test and
  # waits, holding the lock, until the test lets it go on.
  defp pause_once_locked do
    test_process = Process.get(:"$callers") |> List.first()
    task = self()
    handler_id = {:pause_once_locked, task}

    :ok =
      :telemetry.attach(
        handler_id,
        [:server, :repo, :query],
        fn _event, _measurements, metadata, _config ->
          if self() == task and metadata.query =~ ~s|"domain_events"."frozen_events"| and
               metadata.query =~ "FOR UPDATE" do
            :telemetry.detach(handler_id)
            send(test_process, {:locked, task})

            receive do
              :go -> :ok
            end
          end
        end,
        nil
      )
  end

  # Once the calling process ran a query matching `pattern`, it tells the
  # test and waits, holding what the query locked, until the test lets it
  # go on.
  defp pause_once_after(pattern) do
    test_process = Process.get(:"$callers") |> List.first()
    task = self()
    handler_id = {:pause_once_after, task}

    :ok =
      :telemetry.attach(
        handler_id,
        [:server, :repo, :query],
        fn _event, _measurements, metadata, _config ->
          if self() == task and metadata.query =~ pattern do
            :telemetry.detach(handler_id)
            send(test_process, {:locked, task})

            receive do
              :go -> :ok
            end
          end
        end,
        nil
      )
  end

  # What `fun` answered, `:frozen` for a freeze, or the Postgres error it
  # raised, so a deadlock shows in the assertion rather than crash the
  # test.
  defp outcome_of(fun) do
    case fun.() do
      {:ok, %FrozenEventRow{}} -> :frozen
      answer -> answer
    end
  rescue
    error in Postgrex.Error -> {:raised, error.postgres.code}
  end

  # Until a backend waits for a lock, which is the other task waiting for
  # the frozen record the paused one holds.
  defp wait_until_a_lock_is_waited_for(attempts_left \\ 5_000)

  defp wait_until_a_lock_is_waited_for(0), do: flunk("no task waited for the frozen record")

  defp wait_until_a_lock_is_waited_for(attempts_left) do
    %{rows: [[waiting]]} = Repo.query!("SELECT count(*) FROM pg_locks WHERE NOT granted")
    if waiting > 0, do: :ok, else: wait_until_a_lock_is_waited_for(attempts_left - 1)
  end

  defp record!(gathering_id) do
    event = WireEvent.new("RosterChanged", %{"event_id" => gathering_id})

    {:ok, [published]} =
      Repo.transact(fn -> {:ok, Outbox.append(Server.DomainEventsFixture.versioned([event]))} end)

    Position.of(published)
  end

  defp delete_stored(consumer, gathering_id) do
    Repo.delete_all(from parked in ParkedStreamMessageRow, where: parked.consumer == ^consumer)
    Repo.delete_all(from frozen in FrozenEventRow, where: frozen.consumer == ^consumer)

    Repo.query!("DELETE FROM domain_events.consumer_positions WHERE consumer = $1", [consumer])
    Repo.query!("DELETE FROM domain_events.stream_crashes WHERE consumer = $1", [consumer])

    Repo.query!("DELETE FROM domain_events.outbox WHERE payload->>'event_id' = $1", [
      gathering_id
    ])
  end
end
