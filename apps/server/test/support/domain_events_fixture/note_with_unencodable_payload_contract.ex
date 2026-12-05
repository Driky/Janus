defimpl Server.DomainEvents.Contract,
  for: Server.DomainEventsFixture.NoteWithUnencodablePayload do
  use Boundary, classify_to: Server.DomainEventsFixture

  def type(_event), do: "NoteWithUnencodablePayload"

  # A tuple has no JSON form.
  def payload(event), do: %{notebook: event.notebook, note: {:note, event.note_id}}
end
