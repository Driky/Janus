defmodule Server.EventPlanning.Application.DraftEvent do
  @moduledoc """
  Drafts an event with a fixed schedule: a draft, private to its
  organizers until it is published, whose first organizer is the acting
  Person, in the Discord server whose forum it will be posted in. It
  records `EventDrafted` in the same transaction.

  The organizer states the start on the wall clock of an IANA time zone;
  the event keeps it as a UTC instant, converted with the zone's rules
  (see `Server.EventPlanning.Domain.Schedule`).

  Whether the acting Person exists is not checked here, and this context
  does not ask the Identity and Access context: the web layer does, before
  it calls this use case.
  """

  alias Server.EventPlanning.Domain.Description
  alias Server.EventPlanning.Domain.DiscordServerId
  alias Server.EventPlanning.Domain.DraftRequest
  alias Server.EventPlanning.Domain.Event
  alias Server.EventPlanning.Domain.EventDuration
  alias Server.EventPlanning.Domain.IdempotencyKey
  alias Server.EventPlanning.Domain.PersonId
  alias Server.EventPlanning.Domain.Schedule
  alias Server.EventPlanning.Domain.TimeZone
  alias Server.EventPlanning.Domain.Title

  @typedoc """
  The schedule as the organizer states it: the start on the wall clock of
  the zone, `YYYY-MM-DDTHH:MM`, the zone's IANA name and the duration in
  minutes.
  """
  @type schedule :: %{
          starts_at_local: String.t(),
          time_zone: String.t(),
          duration_minutes: integer()
        }

  @type input :: %{
          acting_person_id: String.t(),
          idempotency_key: String.t(),
          discord_server_id: String.t(),
          title: String.t(),
          description: String.t(),
          schedule: schedule()
        }

  @doc """
  Runs the use case with `events`, an implementation of
  `Server.EventPlanning.Domain.EventRepository`, at `now`, the current
  instant, which a start may not be before.
  """
  @spec run(module(), input(), DateTime.t()) :: {:ok, Event.t()}
  def run(events, input, now) do
    {:ok, acting_person_id} = PersonId.new(input.acting_person_id)
    {:ok, idempotency_key} = IdempotencyKey.new(input.idempotency_key)
    {:ok, discord_server_id} = DiscordServerId.new(input.discord_server_id)
    {:ok, title} = Title.new(input.title)
    {:ok, description} = Description.new(input.description)
    {:ok, time_zone} = TimeZone.new(input.schedule.time_zone)
    {:ok, duration} = EventDuration.new(input.schedule.duration_minutes)
    {:ok, starts_at_local} = NaiveDateTime.from_iso8601(input.schedule.starts_at_local <> ":00")
    {:ok, schedule} = Schedule.from_local(starts_at_local, time_zone, duration, now)

    {event, event_drafted} =
      Event.draft(
        events.next_id(),
        discord_server_id,
        acting_person_id,
        title,
        description,
        schedule
      )

    request = %DraftRequest{
      acting_person_id: acting_person_id,
      idempotency_key: idempotency_key,
      event_id: event.id,
      discord_server_id: input.discord_server_id,
      title: input.title,
      description: input.description,
      starts_at: schedule.starts_at,
      time_zone: input.schedule.time_zone,
      duration_minutes: input.schedule.duration_minutes
    }

    :ok = events.add_draft(event, request, [event_drafted])
    {:ok, event}
  end
end
