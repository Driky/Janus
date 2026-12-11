defimpl Server.DomainEvents.Contract, for: Server.EventPlanning.Domain.AttendanceConfirmed do
  # Filed under the context's Infrastructure layer, not Server.DomainEvents.
  use Boundary, classify_to: Server.EventPlanning.Infrastructure

  # The spec's AttendanceConfirmed and its AttendanceConfirmedData: the
  # event's and the participant's IDs only.
  def type(_event), do: "AttendanceConfirmed"

  def payload(event),
    do: %{event_id: event.event_id.value, person_id: event.person_id.value}
end
