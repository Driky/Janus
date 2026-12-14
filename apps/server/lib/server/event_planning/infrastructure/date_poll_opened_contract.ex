defimpl Server.DomainEvents.Contract, for: Server.EventPlanning.Domain.DatePollOpened do
  # Filed under the context's Infrastructure layer, not Server.DomainEvents.
  use Boundary, classify_to: Server.EventPlanning.Infrastructure

  # The spec's DatePollOpened and its DatePollOpenedData: the event's ID,
  # the ID of the poll opened and the PersonId of the organizer who opened
  # it.
  def type(_event), do: "DatePollOpened"

  def payload(event),
    do: %{
      event_id: event.event_id.value,
      date_poll_id: event.date_poll_id.value,
      person_id: event.person_id.value
    }
end
