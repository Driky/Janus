defimpl Server.DomainEvents.Contract, for: Server.EventPlanning.Domain.EventScheduled do
  # Filed under the context's Infrastructure layer, not Server.DomainEvents.
  use Boundary, classify_to: Server.EventPlanning.Infrastructure

  # The spec's EventScheduled and its EventScheduledData: the event's ID,
  # the PersonId of the organizer who set the date, null when auto-accept
  # chose it, and the schedule set, its start as a UTC instant, the zone it
  # was stated in and its duration.
  def type(_event), do: "EventScheduled"

  def payload(event),
    do: %{
      event_id: event.event_id.value,
      person_id: event.person_id && event.person_id.value,
      schedule: %{
        starts_at: DateTime.to_iso8601(event.schedule.starts_at),
        time_zone: event.schedule.time_zone.name,
        duration_minutes: event.schedule.duration.minutes
      }
    }
end
