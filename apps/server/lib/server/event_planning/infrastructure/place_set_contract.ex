defimpl Server.DomainEvents.Contract, for: Server.EventPlanning.Domain.PlaceSet do
  # Filed under the context's Infrastructure layer, not Server.DomainEvents.
  use Boundary, classify_to: Server.EventPlanning.Infrastructure

  # The spec's PlaceSet and its PlaceSetData: the event's ID, the PersonId
  # of the organizer who set the place, and the place as kept, null once
  # it is cleared.
  def type(_event), do: "PlaceSet"

  def payload(event),
    do: %{
      event_id: event.event_id.value,
      person_id: event.person_id.value,
      place: event.place && event.place.value
    }
end
