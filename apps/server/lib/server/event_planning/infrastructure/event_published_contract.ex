defimpl Server.DomainEvents.Contract, for: Server.EventPlanning.Domain.EventPublished do
  # Filed under the context's Infrastructure layer, not Server.DomainEvents.
  use Boundary, classify_to: Server.EventPlanning.Infrastructure

  # The spec's EventPublished and its EventPublishedData: the event's ID only.
  def type(_event), do: "EventPublished"
  def payload(event), do: %{event_id: event.event_id.value}
end
