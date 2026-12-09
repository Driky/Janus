defimpl Server.DomainEvents.Contract, for: Server.EventPlanning.Domain.InterestDeclared do
  # Filed under the context's Infrastructure layer, not Server.DomainEvents.
  use Boundary, classify_to: Server.EventPlanning.Infrastructure

  # The spec's InterestDeclared and its InterestDeclaredData: the event's
  # and the Person's IDs only.
  def type(_event), do: "InterestDeclared"

  def payload(event),
    do: %{event_id: event.event_id.value, person_id: event.person_id.value}
end
