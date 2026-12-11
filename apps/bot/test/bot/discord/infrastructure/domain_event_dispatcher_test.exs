defmodule Bot.Discord.Infrastructure.DomainEventDispatcherTest do
  use ExUnit.Case, async: true

  import Bot.Test.DomainEvents
  import ExUnit.CaptureLog
  import Mox

  alias Bot.Discord.Infrastructure.DomainEventDispatcher

  setup :set_mox_private
  setup :verify_on_exit!

  # Long enough that no handler of a test runs into it.
  @never 60_000

  setup do
    {:ok, task_supervisor: start_supervised!(Task.Supervisor)}
  end

  test "hands the domain event to every configured handler", %{task_supervisor: task_supervisor} do
    event = roster_changed("0193f1a2-0000-7000-8000-000000000001")
    position = "7421-7"
    handlers = [Bot.DomainEventHandlerMock, Bot.OtherDomainEventHandlerMock]
    expect(Bot.DomainEventHandlerMock, :handle_event, fn ^event -> :ok end)
    expect(Bot.OtherDomainEventHandlerMock, :handle_event, fn ^event -> :ok end)

    :ok =
      DomainEventDispatcher.dispatch(event, position,
        handlers: handlers,
        task_supervisor: task_supervisor,
        timeout: 1_000
      )
  end

  # Each handler is its own failure domain: whatever way one fails, the
  # failure is logged with what names it, and the others still run.
  for kind <- [:raise, :throw, :exit] do
    test "logs a handler that fails with #{kind} and still runs the others", %{
      task_supervisor: task_supervisor
    } do
      event_id = "0193f1a2-0000-7000-8000-000000000002"
      event = roster_changed(event_id)
      position = "7421-8"
      test_process = self()
      handlers = [Bot.DomainEventHandlerMock, Bot.OtherDomainEventHandlerMock]
      expect(Bot.DomainEventHandlerMock, :handle_event, fn ^event -> fail(unquote(kind)) end)

      expect(Bot.OtherDomainEventHandlerMock, :handle_event, fn ^event ->
        send(test_process, :other_handler_ran)
        :ok
      end)

      log =
        capture_log(fn ->
          DomainEventDispatcher.dispatch(event, position,
            handlers: handlers,
            task_supervisor: task_supervisor,
            timeout: 1_000
          )
        end)

      assert_received :other_handler_ran

      assert log =~
               "The domain event handler Bot.DomainEventHandlerMock failed on RosterChanged " <>
                 "#{event_id} (position #{position}):"
    end
  end

  # A FunctionClauseError's stack frame carries the arguments, here the whole
  # domain event: the server keeps payloads out of its logs, and so does the
  # bot.
  test "logs a handler that fails on no matching clause without the domain event's payload", %{
    task_supervisor: task_supervisor
  } do
    # An event ID no other test's domain event carries: the tests run
    # async, and a log capture takes every process's lines, such as those
    # of the event post tests, which name the shared one.
    payload_value = "0193f1a2-9999-7def-8123-456789abcdef"
    event = roster_changed("0193f1a2-0000-7000-8000-000000000007")
    event = %{event | data: %{event.data | event_id: payload_value}}
    position = "7421-13"
    handlers = [Bot.DomainEventHandlerMock]
    expect(Bot.DomainEventHandlerMock, :handle_event, &only_cancellations/1)

    log =
      capture_log(fn ->
        DomainEventDispatcher.dispatch(event, position,
          handlers: handlers,
          task_supervisor: task_supervisor,
          timeout: 1_000
        )
      end)

    assert log =~ "FunctionClauseError"
    refute log =~ payload_value
  end

  # A handler returns :ok once it did its work; anything else is a failure.
  for returned <- [{:error, :card_gone}, :done] do
    test "logs a handler that returns #{inspect(returned)} and still runs the others", %{
      task_supervisor: task_supervisor
    } do
      event_id = "0193f1a2-0000-7000-8000-000000000003"
      event = roster_changed(event_id)
      position = "7421-9"
      returned = unquote(Macro.escape(returned))
      test_process = self()
      handlers = [Bot.DomainEventHandlerMock, Bot.OtherDomainEventHandlerMock]
      expect(Bot.DomainEventHandlerMock, :handle_event, fn ^event -> returned end)

      expect(Bot.OtherDomainEventHandlerMock, :handle_event, fn ^event ->
        send(test_process, :other_handler_ran)
        :ok
      end)

      log =
        capture_log(fn ->
          DomainEventDispatcher.dispatch(event, position,
            handlers: handlers,
            task_supervisor: task_supervisor,
            timeout: 1_000
          )
        end)

      assert_received :other_handler_ran

      assert log =~
               "The domain event handler Bot.DomainEventHandlerMock failed on RosterChanged " <>
                 "#{event_id} (position #{position}): it returned #{inspect(returned)}"
    end
  end

  # A critical handler has a one-time effect that later handlers depend
  # on: its failure must hold back the Event's later domain events, so the
  # dispatch says so, naming each failed critical handler and why, as the
  # log does, and the handlers that are not critical still all run.
  test "returns a critical failure naming each critical handler that failed and why", %{
    task_supervisor: task_supervisor
  } do
    event_id = "0193f1a2-0000-7000-8000-000000000011"
    event = roster_changed(event_id)
    position = "7421-21"
    handlers = [Bot.CriticalDomainEventHandlerMock, Bot.DomainEventHandlerMock]
    stub(Bot.CriticalDomainEventHandlerMock, :critical?, fn -> true end)
    expect(Bot.CriticalDomainEventHandlerMock, :handle_event, fn ^event -> {:error, :refused} end)
    expect(Bot.DomainEventHandlerMock, :handle_event, fn ^event -> :ok end)

    expected_error =
      "The domain event handler Bot.CriticalDomainEventHandlerMock failed on RosterChanged " <>
        "#{event_id} (position #{position}): it returned {:error, :refused}"

    result =
      with_log(fn ->
        DomainEventDispatcher.dispatch(event, position,
          handlers: handlers,
          task_supervisor: task_supervisor,
          timeout: 1_000
        )
      end)

    assert {{:critical_failure, ^expected_error}, _log} = result
  end

  # A handler that converges is not critical: its failure is logged and
  # moved past, as before, whether it leaves critical?/0 out or says false.
  test "returns ok when only handlers that are not critical failed", %{
    task_supervisor: task_supervisor
  } do
    event = roster_changed("0193f1a2-0000-7000-8000-000000000012")
    position = "7421-22"
    handlers = [Bot.CriticalDomainEventHandlerMock, Bot.DomainEventHandlerMock]
    stub(Bot.CriticalDomainEventHandlerMock, :critical?, fn -> false end)
    expect(Bot.CriticalDomainEventHandlerMock, :handle_event, fn ^event -> {:error, :gone} end)
    expect(Bot.DomainEventHandlerMock, :handle_event, fn ^event -> {:error, :gone} end)

    {result, _log} =
      with_log(fn ->
        DomainEventDispatcher.dispatch(event, position,
          handlers: handlers,
          task_supervisor: task_supervisor,
          timeout: 1_000
        )
      end)

    assert result == :ok
  end

  # A handler's error can carry the domain event, or a Discord response body:
  # the log names the shape of what it returned, never the values in it.
  test "logs only the shape of what a failing handler returned", %{
    task_supervisor: task_supervisor
  } do
    event_id = "0193f1a2-0000-7000-8000-000000000008"
    event = roster_changed(event_id)
    position = "7421-14"
    payload_text = "a payload the log must not hold"
    returned = {:error, {:bad_event, payload_text}}
    expected_shape = "it returned {:error, {:bad_event, a binary}}"
    expect(Bot.DomainEventHandlerMock, :handle_event, fn ^event -> returned end)

    log =
      capture_log(fn ->
        DomainEventDispatcher.dispatch(event, position,
          handlers: [Bot.DomainEventHandlerMock],
          task_supervisor: task_supervisor,
          timeout: 1_000
        )
      end)

    assert log =~ expected_shape
    refute log =~ payload_text
  end

  # The slow handler never returns and the other returns at once, so the
  # timeout only needs to be long enough for a loaded machine to run the
  # other one.
  test "logs a handler that runs past the timeout and still runs the others", %{
    task_supervisor: task_supervisor
  } do
    event_id = "0193f1a2-0000-7000-8000-000000000004"
    event = roster_changed(event_id)
    position = "7421-10"
    timeout = 500
    test_process = self()
    handlers = [Bot.DomainEventHandlerMock, Bot.OtherDomainEventHandlerMock]
    expect(Bot.DomainEventHandlerMock, :handle_event, fn ^event -> Process.sleep(:infinity) end)

    expect(Bot.OtherDomainEventHandlerMock, :handle_event, fn ^event ->
      send(test_process, :other_handler_ran)
      :ok
    end)

    log =
      capture_log(fn ->
        DomainEventDispatcher.dispatch(event, position,
          handlers: handlers,
          task_supervisor: task_supervisor,
          timeout: timeout
        )
      end)

    assert_received :other_handler_ran

    assert log =~
             "The domain event handler Bot.DomainEventHandlerMock failed on RosterChanged " <>
               "#{event_id} (position #{position}): it did not finish within #{timeout} ms"
  end

  # A handler that links a process which then crashes is taken down by the
  # exit signal, which no catch in the handler's own code can see.
  test "logs a handler whose task a linked process takes down and still runs the others", %{
    task_supervisor: task_supervisor
  } do
    event_id = "0193f1a2-0000-7000-8000-000000000005"
    event = roster_changed(event_id)
    position = "7421-11"
    test_process = self()
    handlers = [Bot.DomainEventHandlerMock, Bot.OtherDomainEventHandlerMock]

    expect(Bot.DomainEventHandlerMock, :handle_event, fn ^event ->
      link_exiting_process(:linked_process_broke)
      Process.sleep(:infinity)
    end)

    expect(Bot.OtherDomainEventHandlerMock, :handle_event, fn ^event ->
      send(test_process, :other_handler_ran)
      :ok
    end)

    log =
      capture_log(fn ->
        DomainEventDispatcher.dispatch(event, position,
          handlers: handlers,
          task_supervisor: task_supervisor,
          timeout: 1_000
        )
      end)

    assert_received :other_handler_ran

    assert log =~
             "The domain event handler Bot.DomainEventHandlerMock failed on RosterChanged " <>
               "#{event_id} (position #{position}): it exited: :linked_process_broke"
  end

  # A linked process can exit with a reason that holds the domain event.
  test "logs only the shape of the reason a linked process took a handler down with", %{
    task_supervisor: task_supervisor
  } do
    event_id = "0193f1a2-0000-7000-8000-000000000009"
    event = roster_changed(event_id)
    position = "7421-15"
    payload_text = "a payload the log must not hold"
    expected_shape = "it exited: {:bad_event, a binary}"

    expect(Bot.DomainEventHandlerMock, :handle_event, fn ^event ->
      link_exiting_process({:bad_event, payload_text})
      Process.sleep(:infinity)
    end)

    log =
      capture_log(fn ->
        DomainEventDispatcher.dispatch(event, position,
          handlers: [Bot.DomainEventHandlerMock],
          task_supervisor: task_supervisor,
          timeout: 1_000
        )
      end)

    assert log =~ expected_shape
    refute log =~ payload_text
  end

  # A helper such as GenServer.call/3 exits with :timeout, the reason the
  # handler's own timeout ends its task with too.
  test "logs a linked process that exits with :timeout as an exit, not as the handler's timeout",
       %{task_supervisor: task_supervisor} do
    event_id = "0193f1a2-0000-7000-8000-000000000010"
    event = roster_changed(event_id)
    position = "7421-16"
    expected_why = "(position #{position}): it exited: :timeout"

    expect(Bot.DomainEventHandlerMock, :handle_event, fn ^event ->
      link_exiting_process(:timeout)
      Process.sleep(:infinity)
    end)

    log =
      capture_log(fn ->
        DomainEventDispatcher.dispatch(event, position,
          handlers: [Bot.DomainEventHandlerMock],
          task_supervisor: task_supervisor,
          timeout: @never
        )
      end)

    assert log =~ expected_why
  end

  test "emits a telemetry event for each handler failure", %{task_supervisor: task_supervisor} do
    event_id = "0193f1a2-0000-7000-8000-000000000006"
    event = roster_changed(event_id)
    position = "7421-12"
    handlers = [Bot.DomainEventHandlerMock]
    telemetry_event = DomainEventDispatcher.failure_telemetry_event()

    expected_metadata = %{
      handler: Bot.DomainEventHandlerMock,
      event_type: "RosterChanged",
      event_id: event_id,
      position: position
    }

    attach_telemetry(telemetry_event)
    expect(Bot.DomainEventHandlerMock, :handle_event, fn ^event -> {:error, :card_gone} end)

    capture_log(fn ->
      DomainEventDispatcher.dispatch(event, position,
        handlers: handlers,
        task_supervisor: task_supervisor,
        timeout: 1_000
      )
    end)

    assert_received {:telemetry, ^telemetry_event, %{count: 1}, ^expected_metadata}
  end

  test "names the telemetry event of a handler failure" do
    assert DomainEventDispatcher.failure_telemetry_event() ==
             [:bot, :domain_events, :handler, :failure]
  end

  # Links the calling process, a handler's task, to a process that exits
  # with `reason`. It exits once told to, after the link is set: a process
  # that exited at once could be gone before the link was, and the task be
  # taken down with :noproc instead of `reason`.
  defp link_exiting_process(reason) do
    linked = spawn_link(fn -> receive do: (:exit -> exit(reason)) end)
    send(linked, :exit)
  end

  defp attach_telemetry(telemetry_event) do
    handler_id = make_ref()
    test_process = self()

    :ok =
      :telemetry.attach(
        handler_id,
        telemetry_event,
        fn name, measurements, metadata, _config ->
          send(test_process, {:telemetry, name, measurements, metadata})
        end,
        nil
      )

    on_exit(fn -> :telemetry.detach(handler_id) end)
  end

  defp only_cancellations(%{type: "EventCancelled"}), do: :ok

  defp fail(:raise), do: raise("the handler broke")
  defp fail(:throw), do: throw(:the_handler_broke)
  defp fail(:exit), do: exit(:the_handler_broke)
end
