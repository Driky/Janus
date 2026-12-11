defimpl Server.DomainEvents.Contract, for: Server.EventPlanning.Domain.EventArchived do
  # Filed under the context's Infrastructure layer, not Server.DomainEvents.
  use Boundary, classify_to: Server.EventPlanning.Infrastructure

  # The spec's EventArchived and its EventArchivedData: the event's ID.
  def type(_event), do: "EventArchived"
  def payload(event), do: %{event_id: event.event_id.value}
end
