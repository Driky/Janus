defmodule Server.EventPlanning.Application.SetDate do
  @moduledoc """
  Sets the date of an event, for one of its organizers, fixing it for
  good: the event becomes scheduled with the schedule they state (see
  `Server.EventPlanning.Application.StatedSchedule`), whatever tentative
  date it had. It records `EventScheduled` in the same transaction, which
  the bot reads from the domain event stream to draw the event's post and
  ask everyone interested to confirm.

  A schedule that breaks a rule is refused first, naming the field
  (`{:invalid, [:schedule, field], message}`), whatever the event: a start
  the calendar does not have, a time zone the server does not know, a
  duration out of bounds, a start the zone's clocks skip, or one before
  `now`, the instant of the command, as Publish refuses a draft's. Then
  the set is refused, recording nothing, in this order: an event the
  acting Person may not see is not found (`:not_found`), a draft being
  private to its organizers; a Person who does not organize the event is
  refused (`:not_an_organizer`), whatever their role in its Discord
  server; then a draft (`:not_published`), which gets its date by being
  drafted with it; a scheduled event (`:already_scheduled`), whose date
  moves by a reschedule; an event that took place, is settling up or done
  (`:already_took_place`); and a cancelled event (`:already_cancelled`).

  Only an organizer of the event sets its date, so this context asks the
  Identity and Access context nothing, not even whether the acting Person
  exists, which the web layer checks.

  The repository stores the date only while the stored event still takes
  one, gauging interest or picking a date, in one conditional statement
  that raises the Event version under the row's lock: another set date, a
  cancel or any other write that moved the status on between the read of
  the event and the write refuses the set, as one made after it would be
  (`:already_scheduled`, `:already_cancelled`, ...), rather than
  overwriting the event it changed. So two set dates at once record one
  `EventScheduled`, and a retried submission of one that succeeded is
  refused as scheduled already.
  """

  alias Server.EventPlanning.Application.StatedSchedule
  alias Server.EventPlanning.Domain.Event
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.PersonId

  @typedoc "The event, the acting Person and the schedule they state."
  @type input :: %{
          event_id: String.t(),
          acting_person_id: String.t(),
          schedule: StatedSchedule.t()
        }

  @doc """
  Runs the use case with `events`, an implementation of
  `Server.EventPlanning.Domain.EventRepository`, at `now`, the current
  instant.
  """
  @typedoc "Why a set was refused."
  @type error ::
          :not_found
          | :not_an_organizer
          | :not_published
          | :already_scheduled
          | :already_took_place
          | :already_cancelled
          | {:invalid, field_path :: [atom(), ...], message :: String.t()}

  @spec run(module(), input(), DateTime.t()) :: {:ok, Event.t()} | {:error, error()}
  def run(events, input, now) do
    acting_person_id = PersonId.new!(input.acting_person_id)

    with {:ok, schedule} <- StatedSchedule.parse(input.schedule, now),
         {:ok, event_id} <- event_id(input.event_id),
         {:ok, event} <- events.fetch(event_id),
         :ok <- may_see(event, acting_person_id),
         {:ok, scheduled, recorded} <- Event.set_date(event, schedule, acting_person_id) do
      store(events, scheduled, recorded, acting_person_id)
    end
  end

  defp store(events, scheduled, recorded, acting_person_id) do
    case events.set_date(scheduled, recorded) do
      {:ok, stored} -> {:ok, stored}
      {:error, :date_not_settable} -> as_it_is(events, scheduled, acting_person_id)
    end
  end

  # Another set date, a cancel or any other write that moved the status
  # on committed between the read above and the write: read again, the
  # set is refused as the event now says. An event never goes back to
  # gauging interest or picking a date, so the domain refuses it. Events
  # are never deleted, so it is found; a repository that answered it
  # missing would find no event to set the date of either.
  defp as_it_is(events, scheduled, acting_person_id) do
    case events.fetch(scheduled.id) do
      {:ok, event} ->
        case Event.set_date(event, scheduled.schedule, acting_person_id) do
          {:error, reason} -> {:error, reason}
        end

      {:error, :not_found} ->
        {:error, :not_found}
    end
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
end
