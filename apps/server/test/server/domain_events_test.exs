defmodule Server.DomainEventsTest do
  use Server.DataCase, async: true

  alias Server.DomainEvents
  alias Server.DomainEventsFixture, as: Fixture
  alias Server.DomainEventsFixture.NoteWritten

  describe "transact/2" do
    test "commits the state change with one outbox row per recorded event" do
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

      assert {:ok, ^result} = DomainEvents.transact(work)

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
  end
end
