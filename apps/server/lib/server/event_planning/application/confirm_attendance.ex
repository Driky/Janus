defmodule Server.EventPlanning.Application.ConfirmAttendance do
  @moduledoc """
  Confirms the acting Person's attendance at an event: a participant on
  its roster, Interested, becomes Going, an attendee counted in its
  headcount and its cost splits. It records `AttendanceConfirmed`, then
  `RosterChanged`, in the same transaction, as every change to the
  roster does (see `Server.EventPlanning.Domain.Participation`); the bot
  reads `RosterChanged` from the domain event stream to redraw the
  event's status card.

  It is refused, recording nothing, in this order: an event the acting
  Person may not see, or an ID that is no EventId, is not found
  (`:not_found`), as for declaring interest, a draft being private to its
  organizers; a draft its organizer sees is not published
  (`:not_published`); an event that took place, is settling up, done or
  cancelled is no longer open (`:no_longer_open`); one gauging interest
  or picking a date is not scheduled yet (`:not_scheduled`); from a
  button drawn for a date the event no longer has, its number
  (`expected_schedule_event_version`) not the event's
  (`Server.EventPlanning.Domain.Event.answers_current_date/2`), or from
  a button with no number once a date set or a reschedule changed the
  date publishing set, the date changed (`:date_changed`): the member
  never saw the date they would confirm; and a Person
  with no participation, or one who declined, is not on the roster
  (`:not_on_roster`): anyone joins as Interested first. A participant already Going is answered with
  their participation, and nothing is recorded, so a repeat click reads as
  the first one did, whatever date its button was drawn for. No event holds the settings for accepting new
  attendees or a maximum headcount yet, so neither refuses Going now (see
  `Server.EventPlanning.Domain.Event.takes_going/1`).

  Whether the acting Person exists is not checked here: the web layer asks
  the Identity and Access context before it calls this use case, so the
  acting Person's ID is trusted to be a PersonId.

  The event's status, and the number of its date, are read, and checked,
  before the participation repository's transaction opens, and checked
  again inside it, under a lock on the event's row: a cancel, or the event
  taking place, committed in between refuses the confirmation as no
  longer open, and a reschedule as the date changed, so Going and its
  domain events never land on an event that no longer takes it, nor on a
  date the member never saw. The
  change is stored only from the status it was read in, Interested: of two
  changes of the same participation racing, the second stores nothing,
  and its confirmation is decided again from the participation stored,
  which answers one Going already with it, recording nothing, or records
  Going from the status another request left, so no domain event is ever
  recorded for a change that did not happen.

  The decision is made again as often as the write loses, with no cap: a
  cap would have to answer with a status this request did not produce.
  The loop ends because each new decision follows a change another
  request committed to the same participation between this request's read
  and its write. It goes round only while other requests keep committing
  changes to that participation, and each round makes progress for one
  of them: the request that won stored its change.
  """

  alias Server.EventPlanning.Domain.Event
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.Participation
  alias Server.EventPlanning.Domain.PersonId

  @typedoc """
  The event to confirm attendance at, the acting Person and, from a button
  drawn for a scheduled event, the number of the date it was drawn for
  (`Server.EventPlanning.Domain.Event.answers_current_date/2`).
  """
  @type input :: %{
          required(:event_id) => String.t(),
          required(:acting_person_id) => String.t(),
          optional(:expected_schedule_event_version) => pos_integer() | nil
        }

  @typedoc "Why a confirmation of attendance was refused, nothing being recorded."
  @type error ::
          :not_found
          | :not_published
          | :no_longer_open
          | :not_scheduled
          | :date_changed
          | :not_on_roster

  @doc """
  Runs the use case with `events`, an implementation of
  `Server.EventPlanning.Domain.EventRepository`, and `participations`,
  one of `Server.EventPlanning.Domain.ParticipationRepository`.
  """
  @spec run(module(), module(), input()) :: {:ok, Participation.t()} | {:error, error()}
  def run(events, participations, input) do
    acting_person_id = PersonId.new!(input.acting_person_id)

    with {:ok, event_id} <- event_id(input.event_id),
         {:ok, event} <- events.fetch(event_id),
         :ok <- may_see(event, acting_person_id),
         do: confirm(participations, event, acting_person_id, seen(input))
  end

  defp confirm(participations, event, person_id, seen) do
    current = current(participations, event.id, person_id)

    with {:ok, participation, recorded} <-
           Participation.confirm_attendance(event, person_id, current,
             seen_schedule_event_version: seen
           ),
         do: store(participations, event, current, participation, recorded, seen)
  end

  defp seen(input), do: Map.get(input, :expected_schedule_event_version)

  # A participant already Going records nothing, and nothing changes.
  defp store(_participations, _event, _current, participation, [], _seen),
    do: {:ok, participation}

  defp store(participations, event, current, participation, recorded, seen) do
    case participations.update(participation, current.status, recorded,
           seen_schedule_event_version: seen
         ) do
      :ok ->
        {:ok, participation}

      # Another change of the same participation stored first, between the
      # read above and this write, and recorded its own domain events: the
      # confirmation is decided again from the participation stored (see
      # the moduledoc for why this ends).
      {:error, :status_changed} ->
        confirm(participations, event, participation.person_id, seen)

      # The event was cancelled, or took place, since it was read.
      {:error, :no_longer_open} ->
        {:error, :no_longer_open}

      # Another change set the event's date since it was read: the member
      # never saw the date this would confirm.
      {:error, :date_changed} ->
        {:error, :date_changed}
    end
  end

  # No event has an ID that is no EventId.
  defp event_id(event_id) do
    case EventId.new(event_id) do
      {:ok, event_id} -> {:ok, event_id}
      {:error, {:invalid, _message}} -> {:error, :not_found}
    end
  end

  # A draft the Person does not organize answers as a missing event would:
  # telling them apart would reveal it.
  defp may_see(event, acting_person_id) do
    if Event.visible_to?(event, acting_person_id), do: :ok, else: {:error, :not_found}
  end

  defp current(participations, event_id, person_id) do
    case participations.fetch(event_id, person_id) do
      {:ok, participation} -> participation
      {:error, :not_found} -> nil
    end
  end
end
