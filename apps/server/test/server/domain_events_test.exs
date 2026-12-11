defmodule Server.DomainEventsTest do
  use Server.DataCase, async: true
  use ExUnitProperties

  import ExUnit.CaptureLog

  alias Ecto.Adapters.SQL.Sandbox
  alias Server.DomainEvents
  alias Server.DomainEvents.{Bus, Feed, VersionedDomainEvent}
  alias Server.DomainEventsFixture, as: Fixture

  alias Server.DomainEventsFixture.{
    NoteWithoutContract,
    NoteWithUnencodablePayload,
    NoteWritten,
    WireEvent
  }

  describe "transact/2" do
    test "commits the state change with one outbox row per recorded domain event" do
      notebook = Fixture.create_notebook!()
      first_body = "Bring the tent"
      second_body = "Bring the stove"
      result = :notes_written
      expected_type = "NoteWritten"

      work = fn ->
        first_id = Fixture.write_note(notebook, first_body)
        second_id = Fixture.write_note(notebook, second_body)

        {:ok, result,
         [
           NoteWritten.new(notebook, first_id, first_body),
           NoteWritten.new(notebook, second_id, second_body)
         ]}
      end

      assert {:ok, ^result, _published} = DomainEvents.transact(work)

      assert Fixture.notes(notebook) == [first_body, second_body]

      assert [
               %{
                 type: ^expected_type,
                 payload: %{"notebook" => ^notebook, "body" => ^first_body, "note_id" => _}
               },
               %{
                 type: ^expected_type,
                 payload: %{"notebook" => ^notebook, "body" => ^second_body, "note_id" => _}
               }
             ] = Fixture.outbox(notebook)
    end

    property "numbers the published domain events in emission order, within and across commands" do
      notebook = Fixture.create_notebook!()

      check all batches <- list_of(list_of(string(:alphanumeric), max_length: 4), max_length: 5),
                max_runs: 25 do
        published =
          Enum.flat_map(batches, fn bodies ->
            {:ok, _note_ids, published} =
              DomainEvents.transact(Fixture.write_notes(notebook, bodies))

            published
          end)

        sequences = Enum.map(published, & &1.sequence)

        assert Enum.map(published, & &1.event.body) == List.flatten(batches)
        assert sequences == sequences |> Enum.uniq() |> Enum.sort()
      end
    end

    # occurred_at is the time of each row's own insert, so it rises with
    # the sequence within a transaction (here the test's, which the SQL
    # sandbox wraps around both commands).
    test "gives each published domain event its own occurred_at, rising with its sequence" do
      notebook = Fixture.create_notebook!()

      {:ok, _note_ids, [first, second]} =
        DomainEvents.transact(
          Fixture.write_notes(notebook, ["Bring the tent", "Bring the stove"])
        )

      {:ok, _note_ids, [third]} =
        DomainEvents.transact(Fixture.write_notes(notebook, ["Bring the map"]))

      assert DateTime.compare(first.occurred_at, second.occurred_at) == :lt
      assert DateTime.compare(second.occurred_at, third.occurred_at) == :lt
    end

    # The SQL sandbox runs each test in one transaction, open until the test
    # ends. Recording domain events takes no lock, so a test that has recorded
    # domain events holds up no other test that records them, async or not. Here
    # the other test is a process with a sandbox transaction of its own.
    test "records domain events while another sandboxed transaction that recorded domain events is still open" do
      notebook = Fixture.create_notebook!()
      other_notebook = Fixture.create_notebook!()
      # Far longer than recording one domain event takes.
      record_limit = 2_000

      {:ok, _note_ids, _published} =
        DomainEvents.transact(Fixture.write_notes(notebook, ["Bring the tent"]))

      other_test =
        Task.async(fn ->
          :ok = Sandbox.checkout(Repo)

          try do
            DomainEvents.transact(fn ->
              {:ok, :recorded, [NoteWritten.new(other_notebook, 1, "Bring the stove")]}
            end)
          after
            Sandbox.checkin(Repo)
          end
        end)

      assert {:ok, {:ok, :recorded, [_published]}} = Task.yield(other_test, record_limit)
    end

    test "records the Event version a domain event about an Event comes with, on its row and as published" do
      gathering_id = Ecto.UUID.generate()
      event_version = 4
      domain_event = WireEvent.new("RosterChanged", %{"event_id" => gathering_id})

      {:ok, :recorded, [published]} =
        DomainEvents.transact(fn ->
          {:ok, :recorded, [VersionedDomainEvent.new(domain_event, event_version)]}
        end)

      %{rows: [[stored_version]]} =
        Repo.query!(
          "SELECT event_version FROM domain_events.outbox WHERE sequence = $1",
          [published.sequence]
        )

      assert {published.event, published.event_version, stored_version} ==
               {domain_event, event_version, event_version}
    end

    # The guard that keeps a later command from forgetting the version: the
    # command rolls back rather than record a domain event about an Event
    # that no version orders.
    test "rolls back a command that records a domain event about an Event without its Event version" do
      notebook = Fixture.create_notebook!()
      payload = %{"event_id" => Ecto.UUID.generate(), "notebook" => notebook}
      advice = ~r/VersionedDomainEvent/

      work = fn ->
        Fixture.write_note(notebook, "Bring the tent")
        {:ok, :recorded, [WireEvent.new("RosterChanged", payload)]}
      end

      assert_raise ArgumentError, advice, fn -> DomainEvents.transact(work) end
      assert {Fixture.notes(notebook), Fixture.outbox(notebook)} == {[], []}
    end

    test "rolls back a command that gives an Event version to a domain event about no Event" do
      notebook = Fixture.create_notebook!()
      event_version = 1
      advice = ~r/about no Event/

      work = fn ->
        note_id = Fixture.write_note(notebook, "Bring the tent")

        {:ok, :recorded,
         [
           VersionedDomainEvent.new(
             NoteWritten.new(notebook, note_id, "Bring the tent"),
             event_version
           )
         ]}
      end

      assert_raise ArgumentError, advice, fn -> DomainEvents.transact(work) end
      assert {Fixture.notes(notebook), Fixture.outbox(notebook)} == {[], []}
    end

    test "gives each published domain event a UUIDv7 envelope ID" do
      notebook = Fixture.create_notebook!()
      uuid_version = 7
      rfc_variant = 0b10

      {:ok, _note_ids, [published]} =
        DomainEvents.transact(Fixture.write_notes(notebook, ["Bring the tent"]))

      {:ok, <<_time::48, version::4, _rand_a::12, variant::2, _rand_b::62>>} =
        Ecto.UUID.dump(published.event_id)

      assert {version, variant} == {uuid_version, rfc_variant}
    end

    test "leaves no trace of a command that returns an error" do
      notebook = Fixture.create_notebook!()
      reason = :notebook_full
      test_pid = self()

      bus =
        Bus.on(
          Bus.new(start_supervised!(Task.Supervisor)),
          NoteWritten,
          :spy,
          fn published ->
            send(test_pid, {:handled, published})
            :ok
          end
        )

      work = fn ->
        {:ok, _note_ids, _events} = Fixture.write_notes(notebook, ["Bring the tent"]).()
        {:error, reason}
      end

      assert {:error, ^reason} = DomainEvents.transact(work, bus: bus)

      assert Fixture.notes(notebook) == []
      assert Fixture.outbox(notebook) == []
      refute_received {:handled, _published}
    end

    # A raise, a throw or an exit in a command is a bug, not a business error.
    for {kind, reason} <- [
          error: %RuntimeError{message: "notebook is on fire"},
          throw: :notebook_lost,
          exit: :notebook_closed
        ] do
      test "rolls back a command that ends with #{kind}, dispatches nothing and lets the #{kind} through" do
        notebook = Fixture.create_notebook!()
        kind = unquote(kind)
        reason = unquote(Macro.escape(reason))
        test_pid = self()

        bus =
          Bus.on(
            Bus.new(start_supervised!(Task.Supervisor)),
            NoteWritten,
            :spy,
            fn published ->
              send(test_pid, {:handled, published})
              :ok
            end
          )

        work = fn ->
          {:ok, _note_ids, _events} = Fixture.write_notes(notebook, ["Bring the tent"]).()
          :erlang.raise(kind, reason, [])
        end

        assert caught(fn -> DomainEvents.transact(work, bus: bus) end) == {kind, reason}

        assert Fixture.notes(notebook) == []
        assert Fixture.outbox(notebook) == []
        refute_received {:handled, _published}
      end
    end

    for {label, event_module} <- [
          {"no contract", NoteWithoutContract},
          {"a payload that cannot be encoded", NoteWithUnencodablePayload}
        ] do
      test "rolls back the state change of a command whose domain event has #{label}" do
        notebook = Fixture.create_notebook!()
        event_module = unquote(event_module)

        work = fn ->
          note_id = Fixture.write_note(notebook, "Bring the tent")
          {:ok, note_id, [event_module.new(notebook, note_id)]}
        end

        assert {:error, _exception} = caught(fn -> DomainEvents.transact(work) end)

        assert Fixture.notes(notebook) == []
        assert Fixture.outbox(notebook) == []
      end
    end

    # The outer transaction could still roll back after the inner one had
    # dispatched its domain events, so the handlers would act on a phantom fact.
    test "refuses to run inside another transaction, before running the command" do
      test_pid = self()

      expected_message =
        "Server.DomainEvents.transact/2 cannot run inside a transaction: the outer " <>
          "transaction could still roll back after the domain events were dispatched"

      work = fn ->
        send(test_pid, :work_ran)
        {:ok, :done, []}
      end

      assert_raise ArgumentError, expected_message, fn ->
        Repo.transact(fn -> {:ok, DomainEvents.transact(work)} end)
      end

      refute_received :work_ran
    end
  end

  describe "waking the Feed" do
    test "wakes a subscriber once a command that recorded domain events has committed", %{
      test: test
    } do
      notebook = Fixture.create_notebook!()
      pubsub = start_pubsub(test)
      :ok = Feed.subscribe(pubsub: pubsub)

      {:ok, _note_ids, _published} =
        DomainEvents.transact(Fixture.write_notes(notebook, ["Bring the tent"]), pubsub: pubsub)

      assert_receive {Feed, :appended}
    end

    # Nothing new is in the outbox, so a woken reader would read for nothing.
    test "does not wake a subscriber for a command that recorded no domain events", %{test: test} do
      result = :nothing_to_record
      pubsub = start_pubsub(test)
      :ok = Feed.subscribe(pubsub: pubsub)

      {:ok, ^result, []} = DomainEvents.transact(fn -> {:ok, result, []} end, pubsub: pubsub)

      refute_received {Feed, :appended}
    end

    # The PubSub can be down for a moment (restarting under its supervisor) when
    # a command commits. Readers then find the domain events at their next poll.
    @tag :capture_log
    test "a wake-up that fails neither fails the committed command nor goes unlogged" do
      notebook = Fixture.create_notebook!()
      body = "Bring the tent"
      stopped_pubsub = Server.DomainEventsTest.StoppedPubSub

      {{:ok, _note_ids, [published]}, log} =
        with_log(fn ->
          DomainEvents.transact(Fixture.write_notes(notebook, [body]), pubsub: stopped_pubsub)
        end)

      assert Fixture.notes(notebook) == [body]

      assert log =~
               "domain events wake-up failed after NoteWritten #{published.event_id} " <>
                 "at position #{published.transaction_id}-#{published.sequence}"
    end

    @tag :capture_log
    test "emits a telemetry event for a wake-up that fails" do
      notebook = Fixture.create_notebook!()
      failure_event = [:server, :domain_events, :wake, :failure]
      expected_type = "NoteWritten"
      stopped_pubsub = Server.DomainEventsTest.StoppedPubSub
      telemetry_ref = :telemetry_test.attach_event_handlers(self(), [failure_event])
      on_exit(fn -> :telemetry.detach(telemetry_ref) end)

      {:ok, _note_ids, [published]} =
        DomainEvents.transact(Fixture.write_notes(notebook, ["Bring the tent"]),
          pubsub: stopped_pubsub
        )

      %{event_id: event_id, transaction_id: transaction_id, sequence: sequence} = published

      assert_received {^failure_event, ^telemetry_ref, %{count: 1},
                       %{
                         events: [
                           %{
                             type: ^expected_type,
                             event_id: ^event_id,
                             transaction_id: ^transaction_id,
                             sequence: ^sequence
                           }
                         ]
                       }}
    end
  end

  describe "handler failures" do
    @describetag :capture_log

    for kind <- [:raise, :throw, :exit, :error_tuple, :timeout] do
      test "a handler that fails with #{kind} neither stops the other handlers nor fails the command" do
        notebook = Fixture.create_notebook!()
        body = "Bring the tent"
        handler_timeout = 100
        test_pid = self()

        bus =
          start_supervised!(Task.Supervisor)
          |> Bus.new(timeout: handler_timeout)
          |> Bus.on(NoteWritten, :failing, failing_handler(unquote(kind)))
          |> Bus.on(NoteWritten, :spy, fn published ->
            send(test_pid, {:handled, published.event.body})
            :ok
          end)

        assert {:ok, _note_ids, _published} =
                 DomainEvents.transact(Fixture.write_notes(notebook, [body]), bus: bus)

        assert_receive {:handled, ^body}
      end
    end

    for kind <- [:raise, :throw, :exit, :error_tuple, :timeout] do
      test "logs a handler failing with #{kind}, naming the handler, domain event type, envelope ID and position" do
        notebook = Fixture.create_notebook!()
        handler_timeout = 100

        bus =
          start_supervised!(Task.Supervisor)
          |> Bus.new(timeout: handler_timeout)
          |> Bus.on(NoteWritten, :send_reminder, failing_handler(unquote(kind)))

        {{:ok, _note_ids, [published]}, log} =
          with_log(fn ->
            DomainEvents.transact(Fixture.write_notes(notebook, ["Bring the tent"]), bus: bus)
          end)

        expected =
          "domain event handler send_reminder failed for NoteWritten #{published.event_id} " <>
            "at position #{published.transaction_id}-#{published.sequence}"

        assert log =~ expected
      end
    end

    # Only :ok is success: a handler returning :error or nil by mistake must
    # not pass for one that worked.
    test "logs a handler that returns anything but :ok as failed, naming the returned value" do
      notebook = Fixture.create_notebook!()
      unexpected_return = :error

      bus =
        start_supervised!(Task.Supervisor)
        |> Bus.new()
        |> Bus.on(NoteWritten, :send_reminder, fn _published -> unexpected_return end)

      {{:ok, _note_ids, [published]}, log} =
        with_log(fn ->
          DomainEvents.transact(Fixture.write_notes(notebook, ["Bring the tent"]), bus: bus)
        end)

      expected =
        "domain event handler send_reminder failed for NoteWritten #{published.event_id} " <>
          "at position #{published.transaction_id}-#{published.sequence}: " <>
          "returned #{inspect(unexpected_return)} instead of :ok"

      assert log =~ expected
    end

    test "emits a telemetry event for each handler failure" do
      notebook = Fixture.create_notebook!()
      failure_event = [:server, :domain_events, :handler, :failure]
      handler_name = :send_reminder
      expected_type = "NoteWritten"
      telemetry_ref = :telemetry_test.attach_event_handlers(self(), [failure_event])
      on_exit(fn -> :telemetry.detach(telemetry_ref) end)

      bus =
        start_supervised!(Task.Supervisor)
        |> Bus.new()
        |> Bus.on(NoteWritten, handler_name, failing_handler(:raise))

      {:ok, _note_ids, [published]} =
        DomainEvents.transact(Fixture.write_notes(notebook, ["Bring the tent"]), bus: bus)

      %{event_id: event_id, transaction_id: transaction_id, sequence: sequence} = published

      assert_received {^failure_event, ^telemetry_ref, %{count: 1},
                       %{
                         handler: ^handler_name,
                         type: ^expected_type,
                         event_id: ^event_id,
                         transaction_id: ^transaction_id,
                         sequence: ^sequence
                       }}
    end
  end

  describe "a command process that dies during its dispatch" do
    # A request process can be killed (client gone, shutdown) while it waits
    # for its handlers; the dispatch runs in a process of its own.
    @tag :capture_log
    test "leaves the dispatch running to its deadline, still reporting failures" do
      notebook = Fixture.create_notebook!()
      failure_event = [:server, :domain_events, :handler, :failure]
      handler_name = :send_reminder
      handler_timeout = 100
      report_wait = handler_timeout * 10
      start_wait = 5_000
      test_pid = self()
      telemetry_ref = :telemetry_test.attach_event_handlers(self(), [failure_event])
      on_exit(fn -> :telemetry.detach(telemetry_ref) end)
      tasks = start_supervised!(Task.Supervisor)

      bus =
        tasks
        |> Bus.new(timeout: handler_timeout)
        |> Bus.on(NoteWritten, handler_name, fn _published ->
          send(test_pid, :handler_started)
          receive do: (:never_sent -> :ok)
        end)

      {:ok, command_process} =
        Task.Supervisor.start_child(tasks, fn ->
          DomainEvents.transact(Fixture.write_notes(notebook, ["Bring the tent"]), bus: bus)
        end)

      assert_receive :handler_started, start_wait
      Process.exit(command_process, :kill)

      assert_receive {^failure_event, ^telemetry_ref, %{count: 1},
                      %{handler: ^handler_name, reason: {:exit, :timeout}}},
                     report_wait
    end
  end

  describe "a command process that dies before its dispatch fails" do
    # A request process can be killed while its dispatch waits on the bus's
    # Task.Supervisor, which can then stop (crash, shutdown) before it
    # answers. Nobody is left to hear about the dispatch but the dispatcher.
    @tag :capture_log
    test "lets the dispatcher report the failure itself" do
      notebook = Fixture.create_notebook!()
      failure_event = [:server, :domain_events, :dispatch, :failure]
      expected_type = "NoteWritten"
      start_wait = 5_000
      report_wait = 5_000
      test_pid = self()
      telemetry_ref = :telemetry_test.attach_event_handlers(self(), [failure_event])
      on_exit(fn -> :telemetry.detach(telemetry_ref) end)
      tasks = start_supervised!(Task.Supervisor)
      supervisor = start_unanswering_supervisor(test_pid)
      bus = supervisor |> Bus.new() |> Bus.on(NoteWritten, :quiet, fn _published -> :ok end)

      {:ok, command_process} =
        Task.Supervisor.start_child(tasks, fn ->
          DomainEvents.transact(Fixture.write_notes(notebook, ["Bring the tent"]), bus: bus)
        end)

      command_ref = Process.monitor(command_process)
      assert_receive :task_start_requested, start_wait
      Process.exit(command_process, :kill)
      assert_receive {:DOWN, ^command_ref, :process, ^command_process, :killed}
      [%{event_id: event_id}] = Fixture.outbox(notebook)

      {_result, log} =
        with_log(fn ->
          send(supervisor, :stop)

          assert_receive {^failure_event, ^telemetry_ref, %{count: 1},
                          %{events: [%{type: ^expected_type, event_id: ^event_id}]}},
                         report_wait
        end)

      assert log =~ "domain event dispatch failed for #{expected_type} #{event_id}"
    end
  end

  describe "a dispatch that does not end by its deadline" do
    # The task start calls wait on the bus's Task.Supervisor without a
    # timeout, so a supervisor that does not answer holds the dispatcher.
    @tag :capture_log
    test "stops holding the command, which returns its result, while the dispatcher carries on" do
      notebook = Fixture.create_notebook!()
      failure_event = [:server, :domain_events, :dispatch, :failure]
      handler_timeout = 50
      grace = 50
      return_wait = 5_000
      report_wait = 5_000
      test_pid = self()
      telemetry_ref = :telemetry_test.attach_event_handlers(self(), [failure_event])
      on_exit(fn -> :telemetry.detach(telemetry_ref) end)
      tasks = start_supervised!(Task.Supervisor)
      supervisor = start_unanswering_supervisor(test_pid)

      bus =
        supervisor
        |> Bus.new(timeout: handler_timeout, grace: grace)
        |> Bus.on(NoteWritten, :quiet, fn _published -> :ok end)

      command =
        Task.Supervisor.async_nolink(tasks, fn ->
          with_log(fn ->
            DomainEvents.transact(Fixture.write_notes(notebook, ["Bring the tent"]), bus: bus)
          end)
        end)

      assert {:ok, {{:ok, _note_ids, [published]}, log}} = Task.yield(command, return_wait)
      %{event_id: event_id} = published

      assert log =~ "domain event dispatch failed for NoteWritten #{event_id}"

      assert_received {^failure_event, ^telemetry_ref, %{count: 1},
                       %{events: [%{event_id: ^event_id}]}}

      # The dispatcher is still waiting on the supervisor, and reports for
      # itself once it stops.
      send(supervisor, :stop)

      assert_receive {^failure_event, ^telemetry_ref, %{count: 1},
                      %{events: [%{event_id: ^event_id}]}},
                     report_wait
    end
  end

  describe "dispatch latency" do
    # The command waits for its dispatch, so more deliveries than schedulers,
    # within the bus's max_concurrency, must not queue up behind each other. Each handler blocks until the test
    # releases it, so only deliveries that run at once can all report.
    test "runs every delivery of a command at once, up to max_concurrency" do
      notebook = Fixture.create_notebook!()
      deliveries = System.schedulers_online() + 1
      bodies = Enum.map(1..deliveries, &"Note #{&1}")
      # Far beyond start_wait, so no handler is killed to free its slot.
      handler_timeout = 60_000
      start_wait = 5_000
      test_pid = self()
      tasks = start_supervised!(Task.Supervisor)

      bus =
        tasks
        |> Bus.new(timeout: handler_timeout, max_concurrency: deliveries)
        |> Bus.on(NoteWritten, :blocking, fn _published ->
          send(test_pid, {:started, self()})
          receive do: (:release -> :ok)
        end)

      command =
        Task.Supervisor.async(tasks, fn ->
          DomainEvents.transact(Fixture.write_notes(notebook, bodies), bus: bus)
        end)

      handlers = receive_started(deliveries, start_wait)
      Enum.each(handlers, &send(&1, :release))

      assert {:ok, _note_ids, _published} = Task.await(command)
    end
  end

  describe "dispatch concurrency" do
    # Handlers may use the Repo, so a command with many deliveries must not
    # take every connection of the pool at once.
    test "runs at most max_concurrency deliveries at once, starting the next when one ends" do
      notebook = Fixture.create_notebook!()
      max_concurrency = 2
      bodies = ["Bring the tent", "Bring the stove", "Bring the map"]
      handler_timeout = 60_000
      start_wait = 5_000
      no_start_wait = 200
      test_pid = self()
      tasks = start_supervised!(Task.Supervisor)

      bus =
        tasks
        |> Bus.new(timeout: handler_timeout, max_concurrency: max_concurrency)
        |> Bus.on(NoteWritten, :blocking, fn _published ->
          send(test_pid, {:started, self()})
          receive do: (:release -> :ok)
        end)

      command =
        Task.Supervisor.async(tasks, fn ->
          DomainEvents.transact(Fixture.write_notes(notebook, bodies), bus: bus)
        end)

      [first | others] = receive_started(max_concurrency, start_wait)
      refute_receive {:started, _handler}, no_start_wait
      send(first, :release)
      last = receive_started(1, start_wait)
      Enum.each(others ++ last, &send(&1, :release))

      assert {:ok, _note_ids, _published} = Task.await(command)
    end
  end

  defp failing_handler(:raise), do: fn _published -> raise "the mail server is down" end
  defp failing_handler(:throw), do: fn _published -> throw(:mail_lost) end
  defp failing_handler(:exit), do: fn _published -> exit(:mail_server_gone) end
  defp failing_handler(:error_tuple), do: fn _published -> {:error, :mailbox_full} end

  defp failing_handler(:timeout) do
    fn _published ->
      receive do
        :never_sent -> :ok
      end
    end
  end

  # Stands in for the bus's Task.Supervisor: it tells the test when a task
  # start reaches it, never answers, and stops when the test says so.
  defp start_unanswering_supervisor(test_pid) do
    start_supervised!(
      {Task,
       fn ->
         receive do: ({:"$gen_call", _from, _request} -> send(test_pid, :task_start_requested))
         receive do: (:stop -> :ok)
       end}
    )
  end

  # A PubSub of the test's own, named after the test, so other tests'
  # commands do not wake its subscribers.
  defp start_pubsub(test) do
    _pid = start_supervised!({Phoenix.PubSub, name: test})
    test
  end

  defp receive_started(count, wait) do
    for _handler <- 1..count//1 do
      assert_receive {:started, handler}, wait
      handler
    end
  end

  defp caught(fun) do
    fun.()
  catch
    kind, reason -> {kind, reason}
  end
end
