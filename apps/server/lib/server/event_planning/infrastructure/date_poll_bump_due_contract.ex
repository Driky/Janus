defimpl Server.DomainEvents.Contract, for: Server.EventPlanning.Domain.DatePollBumpDue do
  # Filed under the context's Infrastructure layer, not Server.DomainEvents.
  use Boundary, classify_to: Server.EventPlanning.Infrastructure

  # The spec's DatePollBumpDue and its DatePollBumpDueData: the event's ID
  # and the ID of the poll a bump is due for.
  def type(_event), do: "DatePollBumpDue"

  def payload(event),
    do: %{event_id: event.event_id.value, date_poll_id: event.date_poll_id.value}
end
