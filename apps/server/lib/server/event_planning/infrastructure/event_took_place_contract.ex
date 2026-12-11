defimpl Server.DomainEvents.Contract, for: Server.EventPlanning.Domain.EventTookPlace do
  # Filed under the context's Infrastructure layer, not Server.DomainEvents.
  use Boundary, classify_to: Server.EventPlanning.Infrastructure

  # The event's ID, as the spec's EventTookPlaceData will take it.
  def type(_event), do: "EventTookPlace"
  def payload(event), do: %{event_id: event.event_id.value}
end
