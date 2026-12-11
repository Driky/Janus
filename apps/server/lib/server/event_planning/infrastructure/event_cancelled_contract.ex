defimpl Server.DomainEvents.Contract, for: Server.EventPlanning.Domain.EventCancelled do
  # Filed under the context's Infrastructure layer, not Server.DomainEvents.
  use Boundary, classify_to: Server.EventPlanning.Infrastructure

  # The spec's EventCancelled and its EventCancelledData: the event's ID and
  # the PersonId of the organizer who cancelled it.
  def type(_event), do: "EventCancelled"
  def payload(event), do: %{event_id: event.event_id.value, person_id: event.person_id.value}
end
