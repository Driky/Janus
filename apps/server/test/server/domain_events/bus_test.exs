defmodule Server.DomainEvents.BusTest do
  use Server.DataCase, async: true

  alias Server.DomainEvents
  alias Server.DomainEvents.Bus
  alias Server.DomainEventsFixture, as: Fixture
  alias Server.DomainEventsFixture.{NoteWritten, SpyHandler}

  describe "a bus started from the handler wiring" do
    test "dispatches to the handler modules it lists as best effort" do
      notebook = Fixture.create_notebook!()
      bus_name = :wired_bus
      wiring = %{NoteWritten => [{:spy, :best_effort, SpyHandler}]}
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

    # A typo in the wiring would otherwise start fine and then fail on every
    # event.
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
end
