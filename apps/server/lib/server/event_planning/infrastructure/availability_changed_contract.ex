defimpl Server.DomainEvents.Contract, for: Server.EventPlanning.Domain.AvailabilityChanged do
  # Filed under the context's Infrastructure layer, not Server.DomainEvents.
  use Boundary, classify_to: Server.EventPlanning.Infrastructure

  # The spec's AvailabilityChanged and its AvailabilityChangedData: the
  # event's ID, the ID of the poll voted on and the PersonId of the
  # participant who voted.
  def type(_event), do: "AvailabilityChanged"

  def payload(event),
    do: %{
      event_id: event.event_id.value,
      date_poll_id: event.date_poll_id.value,
      person_id: event.person_id.value
    }
end
