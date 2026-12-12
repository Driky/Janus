defimpl Server.DomainEvents.Contract, for: Server.EventPlanning.Domain.EventRescheduled do
  # Filed under the context's Infrastructure layer, not Server.DomainEvents.
  use Boundary, classify_to: Server.EventPlanning.Infrastructure

  # The spec's EventRescheduled and its EventRescheduledData: the event's
  # ID, the PersonId of the organizer who rescheduled it, the schedule set
  # and the one it replaced, each written as EventScheduled writes its
  # schedule, and the PersonIds of those whose Going it cleared, in the
  # order they joined the roster.
  def type(_event), do: "EventRescheduled"

  def payload(event),
    do: %{
      event_id: event.event_id.value,
      person_id: event.person_id.value,
      schedule: schedule(event.schedule),
      previous_schedule: schedule(event.previous_schedule),
      going_cleared_person_ids: Enum.map(event.going_cleared_person_ids, & &1.value)
    }

  defp schedule(schedule),
    do: %{
      starts_at: DateTime.to_iso8601(schedule.starts_at),
      time_zone: schedule.time_zone.name,
      duration_minutes: schedule.duration.minutes
    }
end
