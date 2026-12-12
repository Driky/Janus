defmodule Server.EventPlanning.Application.DeclareInterest do
  @moduledoc """
  Declares the acting Person's interest in an event: they join its
  roster, Interested, a participant who declined coming back to it, or,
  Going already, go back to Interested, since Interested is an RSVP
  answer too. It records `InterestDeclared`, then
  `RosterChanged`, in the same transaction, as every change to the
  roster does, a status change between Interested and Going included (see
  `Server.EventPlanning.Domain.Participation`); the bot reads
  `RosterChanged` from the domain event stream to redraw the event's
  status card.

  It is refused, recording nothing, in this order: an event the acting
  Person may not see is not found (`:not_found`), as for publishing, a
  draft being private to its organizers; a draft its organizer sees is
  not published (`:not_published`); and an event that took place, is
  settling up, done or cancelled no longer takes interest
  (`:no_longer_open`). A Person already Interested is answered with their
  participation, and nothing is recorded, so a repeat click reads as the
  first one did.

  Whether the acting Person exists is not checked here: the web layer asks
  the Identity and Access context before it calls this use case, so the
  acting Person's ID is trusted to be a PersonId.

  The event's status is read, and checked, before the participation
  repository's transaction opens, and checked again inside it, under a
  lock on the event's row: a status change past Scheduled (a cancel, the
  event taking place) committed in between refuses the declaration as no
  longer open, so an Interested participation and its domain events never
  land on an event that no longer takes interest. A new participation is
  stored only when the Person has none, and a Going or Declined one
  becomes Interested only from the status it was read in: of two changes
  of the same participation racing, the second stores nothing, and its
  declaration is decided again from the participation stored, which
  answers one Interested already with it, recording nothing, or records
  Interested from the Going or Declined another request left, so no
  domain event is ever recorded for a change that did not happen.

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

  @typedoc "The event to declare interest in, and the acting Person."
  @type input :: %{event_id: String.t(), acting_person_id: String.t()}

  @doc """
  Runs the use case with `events`, an implementation of
  `Server.EventPlanning.Domain.EventRepository`, and `participations`,
  one of `Server.EventPlanning.Domain.ParticipationRepository`.
  """
  @spec run(module(), module(), input()) ::
          {:ok, Participation.t()} | {:error, :not_found | :not_published | :no_longer_open}
  def run(events, participations, input) do
    acting_person_id = PersonId.new!(input.acting_person_id)

    # Read outside the transaction that stores the participation, which
    # checks the status again (see the moduledoc).
    with {:ok, event_id} <- event_id(input.event_id),
         {:ok, event} <- events.fetch(event_id),
         :ok <- may_see(event, acting_person_id),
         do: declare(participations, event, acting_person_id)
  end

  defp declare(participations, event, person_id) do
    current = current(participations, event.id, person_id)

    with {:ok, participation, recorded} <-
           Participation.declare_interest(event, person_id, current),
         do: store(participations, event, current, participation, recorded)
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

  # A Person already Interested records nothing, and nothing changes.
  defp store(_participations, _event, _current, participation, []), do: {:ok, participation}

  defp store(participations, event, nil, participation, recorded) do
    result = participations.add(participation, recorded, [])
    stored(result, participations, event, participation)
  end

  # A participant Going or Declined is Interested again, a change from the
  # status they were read in.
  defp store(participations, event, current, participation, recorded) do
    result = participations.update(participation, current.status, recorded, [])
    stored(result, participations, event, participation)
  end

  defp stored(:ok, _participations, _event, participation), do: {:ok, participation}

  # Another change of the same Person's participation stored first,
  # between the read above and this write, and recorded its own domain
  # events: another answer of the Person that stored their first
  # participation, or changed the one read. The declaration is decided
  # again from the participation stored (see the moduledoc for why this
  # ends).
  defp stored({:error, reason}, participations, event, participation)
       when reason in [:participation_exists, :status_changed],
       do: declare(participations, event, participation.person_id)

  # The event was cancelled, or took place, since it was read.
  defp stored({:error, :no_longer_open}, _participations, _event, _participation),
    do: {:error, :no_longer_open}
end
