defimpl Server.DomainEvents.Contract, for: Server.EventPlanning.Domain.DatePollClosed do
  # Filed under the context's Infrastructure layer, not Server.DomainEvents.
  use Boundary, classify_to: Server.EventPlanning.Infrastructure

  # The spec's DatePollClosed and its DatePollClosedData: the event's ID,
  # the ID of the poll closed and why it closed.
  def type(_event), do: "DatePollClosed"

  def payload(event),
    do: %{
      event_id: event.event_id.value,
      date_poll_id: event.date_poll_id.value,
      reason: Atom.to_string(event.reason)
    }
end
