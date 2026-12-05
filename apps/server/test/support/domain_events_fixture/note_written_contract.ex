defimpl Server.DomainEvents.Contract, for: Server.DomainEventsFixture.NoteWritten do
  # Classified with the fixture, as a context classifies its implementations
  # with its Infrastructure layer.
  use Boundary, classify_to: Server.DomainEventsFixture

  def type(_event), do: "NoteWritten"

  def payload(event), do: %{notebook: event.notebook, note_id: event.note_id, body: event.body}
end
