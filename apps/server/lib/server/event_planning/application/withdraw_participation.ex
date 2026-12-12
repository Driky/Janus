defmodule Server.EventPlanning.Application.WithdrawParticipation do
  @moduledoc """
  Withdraws the acting Person from an event, Withdraw on the Overview tab:
  a participant on its roster, Interested or Going, becomes Withdrawn, a
  participant off it, and records `ParticipantWithdrew`, then
  `RosterChanged`, in the same transaction, as every change to the roster
  does (see `Server.EventPlanning.Domain.Participation`). The bot reads
  the first to tell the organizers, and the second to redraw the event's
  status card. The participation is kept, not deleted: they stay a
  participant, and come back on their own by declaring interest, while
  the event accepts new attendees.

  It is refused, recording nothing, in this order: an event the acting
  Person may not see, or an ID that is no EventId, is not found
  (`:not_found`), as for declining, a draft being private to its
  organizers; a draft its organizer sees is not published
  (`:not_published`); an event that took place, is settling up, done or
  cancelled is no longer open (`:no_longer_open`) (see
  `Server.EventPlanning.Domain.Event.takes_withdrawal/1`); and a Person
  not on the roster, with no participation or Declined, has nothing to
  withdraw from (`:not_on_roster`), as Going refuses them. A participant
  already Withdrawn is answered with their participation, and nothing is
  recorded, so a repeat click reads as the first one did.

  Whether the acting Person exists is not checked here: the web layer asks
  the Identity and Access context before it calls this use case, so the
  acting Person's ID is trusted to be a PersonId.

  The event's status is read, and checked, before the participation
  repository's transaction opens, and checked again inside it, under a
  lock on the event's row, which also advances its Event version: a
  cancel, or the event taking place, committed in between refuses the
  withdrawal as no longer open, so a Withdrawn participation and its
  domain events never land on an event that no longer takes it. The
  change is stored only from the status it was read in, Interested or
  Going: of two changes of the same participation racing, the second
  stores nothing, and its withdrawal is decided again from the
  participation stored, which answers one Withdrawn already with it,
  recording nothing, refuses one Declined meanwhile as not on the roster,
  or records Withdrawn from the status another request left, so no domain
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

  @typedoc "The event to withdraw from, and the acting Person."
  @type input :: %{event_id: String.t(), acting_person_id: String.t()}

  @typedoc "Why a withdrawal was refused, nothing being recorded."
  @type error :: :not_found | :not_published | :no_longer_open | :not_on_roster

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
         do: withdraw(participations, event, acting_person_id)
  end

  defp withdraw(participations, event, person_id) do
    current = current(participations, event.id, person_id)

    with {:ok, participation, recorded} <-
           Participation.withdraw_participation(event, person_id, current),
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

  # A participant already Withdrawn records nothing, and nothing changes.
  defp store(_participations, _event, _current, participation, []), do: {:ok, participation}

  # A participant Interested or Going is Withdrawn, a change from the
  # status they were read in; one with no participation never gets here,
  # refused as not on the roster.
  defp store(participations, event, current, participation, recorded) do
    result = participations.update(participation, current.status, recorded, [])
    stored(result, participations, event, participation)
  end

  defp stored(:ok, _participations, _event, participation), do: {:ok, participation}

  # Another change of the same Person's participation stored first,
  # between the read above and this write, and recorded its own domain
  # events. The withdrawal is decided again from the participation stored
  # (see the moduledoc for why this ends).
  defp stored({:error, :status_changed}, participations, event, participation),
    do: withdraw(participations, event, participation.person_id)

  # The event was cancelled, or took place, since it was read.
  defp stored({:error, :no_longer_open}, _participations, _event, _participation),
    do: {:error, :no_longer_open}
end
