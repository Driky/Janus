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
  end
end
