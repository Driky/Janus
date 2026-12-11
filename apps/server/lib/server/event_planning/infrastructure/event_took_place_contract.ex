defimpl Server.DomainEvents.Contract, for: Server.EventPlanning.Domain.EventTookPlace do
  # Filed under the context's Infrastructure layer, not Server.DomainEvents.
  use Boundary, classify_to: Server.EventPlanning.Infrastructure

  # The spec's EventTookPlace and its EventTookPlaceData: the event's ID.
  def type(_event), do: "EventTookPlace"
  def payload(event), do: %{event_id: event.event_id.value}
end
