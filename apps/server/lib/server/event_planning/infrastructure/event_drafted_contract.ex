defimpl Server.DomainEvents.Contract, for: Server.EventPlanning.Domain.EventDrafted do
  # Filed under the context's Infrastructure layer, not Server.DomainEvents.
  use Boundary, classify_to: Server.EventPlanning.Infrastructure

  # The spec's EventDrafted and its EventDraftedData: the event's ID and
  # the mode it was drafted in.
  def type(_event), do: "EventDrafted"

  def payload(event),
    do: %{event_id: event.event_id.value, mode: Atom.to_string(event.mode)}
end
