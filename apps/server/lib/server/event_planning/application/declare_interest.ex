defmodule Server.EventPlanning.Application.DeclareInterest do
  @moduledoc """
  Declares the acting Person's interest in an event: they join its
  roster, Interested. It records `InterestDeclared`, then `RosterChanged`,
  in the same transaction, as every change to the roster does (see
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
  land on an event that no longer takes interest.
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
         current = current(participations, event.id, acting_person_id),
         {:ok, participation, recorded} <-
           Participation.declare_interest(event, acting_person_id, current) do
      store(participations, current, participation, recorded)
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

  # A Person already Interested records nothing, and nothing changes.
  defp store(_participations, _current, participation, []), do: {:ok, participation}

  # Another declaration of the same Person stored theirs first, between the
  # read above and this write, and recorded the one InterestDeclared and
  # RosterChanged: the Person is answered with the participation stored.
  defp store(participations, nil, participation, recorded) do
    case participations.add(participation, recorded) do
      :ok ->
        {:ok, participation}

      {:error, :participation_exists} ->
        participations.fetch(participation.event_id, participation.person_id)

      # The event was cancelled, or took place, since it was read.
      {:error, :no_longer_open} ->
        {:error, :no_longer_open}
    end
  end

  # A participant Going is Interested again, a change of the status they
  # were read in.
  defp store(participations, current, participation, recorded) do
    case participations.update(participation, current.status, recorded) do
      :ok -> {:ok, participation}
      {:error, :no_longer_open} -> {:error, :no_longer_open}
    end
  end
end
