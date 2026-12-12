defmodule Server.EventPlanning.Application.DeclineParticipation do
  @moduledoc """
  Declines the acting Person's participation in an event, Can't make it:
  they become Declined, a participant off its roster. A Person with no
  participation records `ParticipationDeclined` alone, since they never
  were on the roster; a participant Interested or Going leaves it, and
  records `ParticipationDeclined`, then `RosterChanged`, in the same
  transaction, as every change to the roster does (see
  `Server.EventPlanning.Domain.Participation`). The bot reads both from
  the domain event stream to redraw the event's status card, whose
  Declined count a decline changes either way. A participant who declined
  comes back by declaring interest, as anyone joins.

  It is refused, recording nothing, in this order: an event the acting
  Person may not see, or an ID that is no EventId, is not found
  (`:not_found`), as for declaring interest, a draft being private to its
  organizers; a draft its organizer sees is not published
  (`:not_published`); and an event that took place, is settling up, done
  or cancelled is no longer open (`:no_longer_open`) (see
  `Server.EventPlanning.Domain.Event.takes_decline/1`); from a button drawn
  for a date the event no longer has, its number
  (`expected_schedule_event_version`) not the event's, or from a button
  with no number once a date set or a reschedule changed the date
  publishing set, the date changed (`:date_changed`): the member answered
  for a date they no longer face;
  and a participant
  who withdrew is refused as withdrawn (`:withdrawn`), since Declined
  would let them skip the rule that they come back on their own only while
  the event accepts new attendees (see
  `Server.EventPlanning.Domain.Participation.decline_participation/4`). A
  Person already Declined is answered with their participation, and
  nothing is recorded, so a repeat click reads as the first one did,
  whatever date its button was drawn for.

  Whether the acting Person exists is not checked here: the web layer asks
  the Identity and Access context before it calls this use case, so the
  acting Person's ID is trusted to be a PersonId.

  The event's status, and the number of its date, are read, and checked,
  before the participation repository's transaction opens, and checked
  again inside it, under a lock on the event's row: a cancel, or the event
  taking place, committed in between refuses the decline as no longer
  open, and a reschedule as the date changed, so a Declined participation
  and its domain events never land on an event that no longer takes it,
  nor answer a date the member never saw. A new participation is stored only when the Person has
  none, and a change only from the status it was read in, Interested or
  Going: of two answers of the same Person racing, the second stores
  nothing, and its decline is decided again from the participation
  stored, which answers one Declined already with it, recording nothing,
  or records Declined from the status another request left, so no domain
  event is ever recorded for a change that did not happen.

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
  The event to decline, the acting Person and, from a button drawn for a
  scheduled event, the number of the date it was drawn for
  (`Server.EventPlanning.Domain.Event.answers_current_date/2`).
  """
  @type input :: %{
          required(:event_id) => String.t(),
          required(:acting_person_id) => String.t(),
          optional(:expected_schedule_event_version) => pos_integer() | nil
        }

  @typedoc "Why a decline was refused, nothing being recorded."
  @type error :: :not_found | :not_published | :no_longer_open | :date_changed | :withdrawn

  @doc """
  Runs the use case with `events`, an implementation of
  `Server.EventPlanning.Domain.EventRepository`, and `participations`,
  one of `Server.EventPlanning.Domain.ParticipationRepository`.
  """
  @spec run(module(), module(), input()) :: {:ok, Participation.t()} | {:error, error()}
  def run(events, participations, input) do
    acting_person_id = PersonId.new!(input.acting_person_id)

    # Read outside the transaction that stores the participation, which
    # checks the status again (see the moduledoc).
    with {:ok, event_id} <- event_id(input.event_id),
         {:ok, event} <- events.fetch(event_id),
         :ok <- may_see(event, acting_person_id),
         do: decline(participations, event, acting_person_id, seen(input))
  end

  defp decline(participations, event, person_id, seen) do
    current = current(participations, event.id, person_id)

    with {:ok, participation, recorded} <-
           Participation.decline_participation(event, person_id, current,
             seen_schedule_event_version: seen
           ),
         do: store(participations, event, current, participation, recorded, seen)
  end

  defp seen(input), do: Map.get(input, :expected_schedule_event_version)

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

  # A Person already Declined records nothing, and nothing changes.
  defp store(_participations, _event, _current, participation, [], _seen),
    do: {:ok, participation}

  defp store(participations, event, nil, participation, recorded, seen) do
    result = participations.add(participation, recorded, seen_schedule_event_version: seen)
    stored(result, participations, event, participation, seen)
  end

  # A participant Interested or Going is Declined, a change from the status
  # they were read in.
  defp store(participations, event, current, participation, recorded, seen) do
    result =
      participations.update(participation, current.status, recorded,
        seen_schedule_event_version: seen
      )

    stored(result, participations, event, participation, seen)
  end

  defp stored(:ok, _participations, _event, participation, _seen), do: {:ok, participation}

  # Another change of the same Person's participation stored first,
  # between the read above and this write, and recorded its own domain
  # events: another answer that stored their first participation, or
  # changed the one read. The decline is decided again from the
  # participation stored (see the moduledoc for why this ends).
  defp stored({:error, reason}, participations, event, participation, seen)
       when reason in [:participation_exists, :status_changed],
       do: decline(participations, event, participation.person_id, seen)

  # The event was cancelled, or took place, or another change set its
  # date, since it was read.
  defp stored({:error, reason}, _participations, _event, _participation, _seen)
       when reason in [:no_longer_open, :date_changed],
       do: {:error, reason}
end
