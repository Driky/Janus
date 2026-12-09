defmodule Server.DomainEvents.BusTest do
  use Server.DataCase, async: true

  import ExUnit.CaptureLog

  alias Server.DomainEvents
  alias Server.DomainEvents.Bus
  alias Server.DomainEventsFixture, as: Fixture
  alias Server.DomainEventsFixture.{NoteWritten, SpyHandler}

  describe "a bus started from the handler wiring" do
    test "dispatches to the handler modules it lists as best effort" do
      notebook = Fixture.create_notebook!()
      bus_name = :wired_bus
      wiring = %{NoteWritten => [{:spy, :best_effort, SpyHandler}]}
      :ok = SpyHandler.report_to(notebook)
      start_supervised!({Bus, name: bus_name, handlers: wiring})

      {:ok, _note_ids, [published]} =
        DomainEvents.transact(Fixture.write_notes(notebook, ["Bring the tent"]),
          bus: Bus.fetch(bus_name)
        )

      assert_receive {:handled, ^published}
    end

    # A must-happen effect listed here would be lost if the node died
    # between commit and dispatch; it belongs to a consumer of the outbox.
    test "refuses to start with a handler that is not marked best effort" do
      wiring = %{NoteWritten => [{:send_invitation, :durable, SpyHandler}]}

      assert {:error, {{:EXIT, {%ArgumentError{message: message}, _stacktrace}}, _start}} =
               start_supervised({Bus, name: :misclassified_bus, handlers: wiring})

      assert message =~ "send_invitation"
      assert message =~ "consumer of the outbox"
    end

    # A bus value outlives a restart of its Task.Supervisor: a command may
    # have fetched it just before.
    @tag :capture_log
    test "a bus fetched before its supervisor restarted still dispatches" do
      notebook = Fixture.create_notebook!()
      bus_name = :restarted_bus
      wiring = %{NoteWritten => [{:spy, :best_effort, SpyHandler}]}
      :ok = SpyHandler.report_to(notebook)
      start_supervised!({Bus, name: bus_name, handlers: wiring})
      bus = Bus.fetch(bus_name)
      :ok = stop_supervised!(bus_name)
      start_supervised!({Bus, name: bus_name, handlers: wiring})

      {:ok, _note_ids, [published]} =
        DomainEvents.transact(Fixture.write_notes(notebook, ["Bring the tent"]), bus: bus)

      assert_receive {:handled, ^published}
    end

    # A supervisor left running would make every later start under the name
    # fail as already started.
    test "refuses to start with an infinite timeout, leaving nothing registered under its name" do
      bus_name = :unbounded_bus
      wiring = %{NoteWritten => [{:spy, :best_effort, SpyHandler}]}

      assert {:error, {{:EXIT, {%ArgumentError{}, _stacktrace}}, _start}} =
               start_supervised({Bus, name: bus_name, handlers: wiring, timeout: :infinity})

      assert Process.whereis(bus_name) == nil
    end

    # A typo in the wiring would otherwise start fine and then fail on every
    # domain event.
    for {label, handler_module} <- [
          {"does not exist", Server.DomainEventsFixture.NoSuchHandler},
          {"does not export handle/1", NoteWritten}
        ] do
      test "refuses to start with a handler module that #{label}" do
        handler_module = unquote(handler_module)
        wiring = %{NoteWritten => [{:send_reminder, :best_effort, handler_module}]}

        assert {:error, {{:EXIT, {%ArgumentError{message: message}, _stacktrace}}, _start}} =
                 start_supervised({Bus, name: :miswired_bus, handlers: wiring})

        assert message =~ "send_reminder"
        assert message =~ inspect(handler_module)
        assert message =~ "handle/1"
      end
    end
  end

  describe "new/2" do
    # Without a finite timeout, a bounded concurrency and a finite grace,
    # nothing bounds how long a committed command waits for its dispatch.
    for {option, value} <- [
          timeout: :infinity,
          timeout: 0,
          max_concurrency: :infinity,
          max_concurrency: 0,
          grace: :infinity,
          grace: 0
        ] do
      test "refuses a #{option} of #{inspect(value)}" do
        option = unquote(option)
        value = unquote(value)
        supervisor = start_supervised!(Task.Supervisor)

        assert_raise ArgumentError, ~r/#{option}.*positive integer/, fn ->
          Bus.new(supervisor, [{option, value}])
        end
      end
    end
  end

  describe "a dispatch that cannot run" do
    # The bus's Task.Supervisor can be down (crashed and restarting, or
    # stopped during shutdown) while a command commits.
    test "leaves the committed command's result alone and logs the failure with its domain events" do
      notebook = Fixture.create_notebook!()
      body = "Bring the tent"
      bus_name = :stopped_bus
      wiring = %{NoteWritten => [{:spy, :best_effort, SpyHandler}]}
      start_supervised!({Bus, name: bus_name, handlers: wiring})
      bus = Bus.fetch(bus_name)
      :ok = stop_supervised!(bus_name)

      {result, log} =
        with_log(fn -> DomainEvents.transact(Fixture.write_notes(notebook, [body]), bus: bus) end)

      assert {:ok, _note_ids, [published]} = result
      assert Fixture.notes(notebook) == [body]

      assert log =~
               "domain event dispatch failed for NoteWritten #{published.event_id} " <>
                 "at position #{published.transaction_id}-#{published.sequence}"
    end

    test "emits a telemetry event naming the domain events whose dispatch failed" do
      notebook = Fixture.create_notebook!()
      failure_event = [:server, :domain_events, :dispatch, :failure]
      expected_type = "NoteWritten"
      bus_name = :stopped_telemetry_bus
      wiring = %{NoteWritten => [{:spy, :best_effort, SpyHandler}]}
      telemetry_ref = :telemetry_test.attach_event_handlers(self(), [failure_event])
      on_exit(fn -> :telemetry.detach(telemetry_ref) end)
      start_supervised!({Bus, name: bus_name, handlers: wiring})
      bus = Bus.fetch(bus_name)
      :ok = stop_supervised!(bus_name)

      {{:ok, _note_ids, [published]}, _log} =
        with_log(fn ->
          DomainEvents.transact(Fixture.write_notes(notebook, ["Bring the tent"]), bus: bus)
        end)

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
end
