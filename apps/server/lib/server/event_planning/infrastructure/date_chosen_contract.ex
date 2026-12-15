defimpl Server.DomainEvents.Contract, for: Server.EventPlanning.Domain.DateChosen do
  # Filed under the context's Infrastructure layer, not Server.DomainEvents.
  use Boundary, classify_to: Server.EventPlanning.Infrastructure

  # The spec's DateChosen and its DateChosenData: the event's ID, the IDs of
  # the poll and of the date option chosen, and the PersonId of the
  # organizer who picked it, null when auto-accept chose it.
  def type(_event), do: "DateChosen"

  def payload(event),
    do: %{
      event_id: event.event_id.value,
      date_poll_id: event.date_poll_id.value,
      option_id: event.option_id.value,
      person_id: event.person_id && event.person_id.value
    }
end
