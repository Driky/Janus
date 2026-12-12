defmodule Server.EventPlanning.Application.RescheduleEvent do
  @moduledoc """
  Reschedules a scheduled event, for one of its organizers, moving its
  date to the schedule they state (see
  `Server.EventPlanning.Application.StatedSchedule`), and turns every
  participant Going back to Interested, in their place on the roster,
  since their confirmation was for the old date. It records
  `EventRescheduled` (the schedule set, the one it replaced, and who was
  Going), then `RosterChanged` when anyone was Going, in the same
  transaction, which the bot reads from the domain event stream to draw
  the event's post with the new date and ask everyone Interested to
  confirm again.

  A schedule that breaks a rule is refused first, naming the field
  (`{:invalid, [:schedule, field], message}`), whatever the event, as for
  setting the date, but for a start before `now`, the instant of the
  command. Then the reschedule is refused, recording nothing, in this
  order: an event the acting Person may not see, or an ID that is no
  EventId, is not found (`:not_found`), a draft being private to its
  organizers; a Person who does not organize the event is refused
  (`:not_an_organizer`), whatever their role in its Discord server; then
  a draft (`:not_published`); an event gauging interest or picking a
  date (`:not_scheduled`), whose date is set by Set date; an event that
  took place, is settling up or done (`:already_took_place`); and a
  cancelled event (`:already_cancelled`); last, a start before `now`
  (`{:invalid, [:schedule, :starts_at_local], message}`), only for a
  reschedule that moves the moment, its start instant or its duration:
  the date the event has, or the same moment in another time zone, is
  taken while the event is scheduled, its start passed or not, so the
  prefilled form submitted unchanged once the event started is answered
  as below, and a correction of the time zone alone is stored. The date
  the event already has
  (the same start, zone and duration) stores nothing and records
  nothing, those Going staying Going, so a retried submission is
  harmless, and is answered with the event as stored, read again and
  decided again from it: a cancel committed since refuses it, and another
  reschedule committed since is moved back to the date asked for, the
  last write winning, so another date is never answered as success. A
  change of time zone alone, at the same instant for as long, records
  `EventRescheduled` and stores the zone, but clears nobody Going and
  records no `RosterChanged`: the moment they confirmed for did not
  change.

  Only an organizer of the event reschedules it, so this context asks the
  Identity and Access context nothing, not even whether the acting Person
  exists, which the web layer checks.

  The event and those Going are read before the repository's
  transaction, which stores the reschedule only while the stored event is
  still scheduled with the date read and its participants Going are
  exactly those read, under the event row's lock, which also advances its
  Event version and keeps every participation of the event from changing
  until it commits. A cancel, the marking as took place, another
  reschedule or a participant's Going or Interested click committed in
  between refuses the write, and the reschedule is decided again from
  what is stored: refused as one made after a cancel or the marking as
  took place would be; after another reschedule, stored from the date
  that one set, so two reschedules at once to different dates both
  store, the last to commit winning, each recording its
  `EventRescheduled` with the date it replaced; after a click, turning
  back exactly those Going then. No domain event is ever recorded for a
  change that did not happen, nor anyone named who was not Going.

  The decision is made again as often as the write loses, with no cap,
  as for withdrawing: each new decision follows a change another request
  committed to the event or its participations between this request's
  read and its write, so it goes round only while other requests keep
  committing, and each round makes progress for one of them.
  """

  alias Server.EventPlanning.Application.StatedSchedule
  alias Server.EventPlanning.Domain.Event
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.EventRescheduled
  alias Server.EventPlanning.Domain.Participation
  alias Server.EventPlanning.Domain.PersonId
  alias Server.EventPlanning.Domain.Schedule

  @typedoc "The event, the acting Person and the schedule they state."
  @type input :: %{
          event_id: String.t(),
          acting_person_id: String.t(),
          schedule: StatedSchedule.t()
        }

  @typedoc "Why a reschedule was refused."
  @type error ::
          :not_found
          | :not_an_organizer
          | :not_published
          | :not_scheduled
          | :already_took_place
          | :already_cancelled
          | {:invalid, field_path :: [atom(), ...], message :: String.t()}

  @doc """
  Runs the use case with `events`, an implementation of
  `Server.EventPlanning.Domain.EventRepository`, and `participations`,
  one of `Server.EventPlanning.Domain.ParticipationRepository`, at `now`,
  the current instant.
  """
  @spec run(module(), module(), input(), DateTime.t()) :: {:ok, Event.t()} | {:error, error()}
  def run(events, participations, input, now) do
    acting_person_id = PersonId.new!(input.acting_person_id)

    with {:ok, schedule} <- StatedSchedule.parse_any_start(input.schedule),
         {:ok, event_id} <- event_id(input.event_id),
         {:ok, event} <- events.fetch(event_id),
         :ok <- may_see(event, acting_person_id) do
      reschedule(events, participations, event, schedule, acting_person_id, now)
    end
  end

  defp reschedule(events, participations, event, schedule, acting_person_id, now) do
    decide(events, participations, event, schedule, acting_person_id, now, fn ->
      as_stored(events, participations, event, schedule, acting_person_id, now)
    end)
  end

  # The date it already has records nothing, and nothing changes, those
  # Going included. A write may have committed since the read above: read
  # again, so the answer is never older than the store, and decided again
  # from what is stored, so a reschedule that a cancel or the marking as
  # took place overtook is refused as one made after it would be, and one
  # that another reschedule overtook moves the event back to the date
  # asked for, the last write winning. Events are never deleted, so it is
  # found.
  defp as_stored(events, participations, read, schedule, acting_person_id, now) do
    with {:ok, event} <- events.fetch(read.id) do
      decide(events, participations, event, schedule, acting_person_id, now, fn ->
        {:ok, event}
      end)
    end
  end

  # The domain decides from `event` and those Going now: a change is
  # stored, once its start is checked against `now`, and nothing to change
  # is answered by `unchanged`, whenever the event starts.
  defp decide(events, participations, event, schedule, acting_person_id, now, unchanged) do
    going = going(participations, event)
    going_ids = Enum.map(going, & &1.person_id)

    with {:ok, rescheduled, recorded} <-
           Event.reschedule(event, schedule, acting_person_id, going_ids) do
      case recorded do
        [] ->
          unchanged.()

        _recorded ->
          with :ok <- not_past_once_moved(event.schedule, schedule, now) do
            store(
              events,
              participations,
              event,
              rescheduled,
              going,
              recorded,
              acting_person_id,
              now
            )
          end
      end
    end
  end

  defp store(events, participations, read, rescheduled, going, recorded, acting_person_id, now) do
    going_ids = Enum.map(going, & &1.person_id)

    case events.reschedule(
           rescheduled,
           read.schedule,
           going_ids,
           turned_back(going, recorded),
           recorded
         ) do
      {:ok, stored} ->
        {:ok, stored}

      # Another write committed between the reads above and the write:
      # decided again from what is stored (see the moduledoc for why this
      # ends). Events are never deleted, so it is found; a repository that
      # answered it missing would find no event to reschedule either.
      {:error, :changed_since_read} ->
        case events.fetch(read.id) do
          {:ok, event} ->
            reschedule(events, participations, event, rescheduled.schedule, acting_person_id, now)

          {:error, :not_found} ->
            {:error, :not_found}
        end
    end
  end

  # A start that has passed is refused only for a reschedule that moves the
  # moment: a change of time zone alone keeps it, and the event is still
  # Scheduled until its end.
  defp not_past_once_moved(current, schedule, now) do
    if Schedule.same_moment?(current, schedule),
      do: :ok,
      else: StatedSchedule.not_past(schedule, now)
  end

  # A draft the Person does not organize answers as a missing event would:
  # telling them apart would reveal it.
  defp may_see(event, acting_person_id) do
    if Event.visible_to?(event, acting_person_id), do: :ok, else: {:error, :not_found}
  end

  # No event has an ID that is no EventId.
  defp event_id(event_id) do
    case EventId.new(event_id) do
      {:ok, event_id} -> {:ok, event_id}
      {:error, {:invalid, _message}} -> {:error, :not_found}
    end
  end

  # The participations Going, in the order they joined the roster.
  defp going(participations, event),
    do: for(%{status: :going} = going <- participations.roster(event.id), do: going)

  # The participations whose Going the reschedule clears, as its
  # EventRescheduled names them, each turned back to Interested.
  defp turned_back(going, [%EventRescheduled{going_cleared_person_ids: cleared} | _recorded]) do
    for participation <- going, participation.person_id in cleared do
      {:ok, interested} = Participation.back_to_interested(participation)
      interested
    end
  end
end
