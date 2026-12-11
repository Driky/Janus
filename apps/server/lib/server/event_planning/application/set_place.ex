defmodule Server.EventPlanning.Application.SetPlace do
  @moduledoc """
  Sets the place of an event, for one of its organizers, so that its
  participants know where it happens: a place
  (`Server.EventPlanning.Domain.Place`), or none, null or blank, which
  clears it. It records `PlaceSet` in the same transaction, which the bot
  reads from the domain event stream to redraw the event's status card.

  A place over its bound is refused first, naming the field
  (`{:invalid, [:place], message}`), whatever the event. Then the set is
  refused, recording nothing, in this order: an event the acting Person
  may not see is not found (`:not_found`), a draft being private to its
  organizers, as for cancelling; a Person who does not organize the event
  is refused (`:not_an_organizer`), whatever their role in its Discord
  server; an event that took place, is settling up or done is refused
  (`:already_took_place`); and a cancelled event is refused
  (`:already_cancelled`). The place the event already has, none
  included, stores nothing and records nothing, so a retried submission
  is harmless, and is answered with the event as stored, read again.

  Only an organizer of the event sets its place, so this context asks the
  Identity and Access context nothing, not even whether the acting Person
  exists, which the web layer checks.

  The repository stores the place only while the stored event still
  takes one, before Took place and not cancelled, in one conditional
  statement: a cancel or the marking as took place that commits between
  the read of the event and the write refuses the set, as one made after
  it would be, rather than overwriting the event it changed. Two sets of
  different places at once both store, the last one to commit winning,
  each recording its `PlaceSet`; a set of the place the event already
  had when it read it stores nothing, so it is ordered before any set
  that changes it. A set racing a publish of the same draft, whether it
  stores or not, is answered with the event as stored: when the publish
  commits in between, a published event with the forum channel the
  publish fixed, never the draft as it read it. A set of the place the
  event already has that a cancel or the marking as took place overtook
  is refused as one made after it would be (`:already_cancelled`,
  `:already_took_place`), though it would have written nothing: it is
  never answered as if it had succeeded on an event that no longer takes
  a place.
  """

  alias Server.EventPlanning.Domain.Event
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.PersonId
  alias Server.EventPlanning.Domain.Place

  @typedoc "The event, the acting Person and the place they set."
  @type input :: %{event_id: String.t(), acting_person_id: String.t(), place: String.t() | nil}

  @typedoc "Why a set was refused."
  @type error ::
          :not_found
          | :not_an_organizer
          | :already_took_place
          | :already_cancelled
          | {:invalid, field_path :: [atom(), ...], message :: String.t()}

  @doc """
  Runs the use case with `events`, an implementation of
  `Server.EventPlanning.Domain.EventRepository`.
  """
  @spec run(module(), input()) :: {:ok, Event.t()} | {:error, error()}
  def run(events, input) do
    acting_person_id = PersonId.new!(input.acting_person_id)

    with {:ok, place} <- place(input.place),
         {:ok, event_id} <- event_id(input.event_id),
         {:ok, event} <- events.fetch(event_id),
         :ok <- may_see(event, acting_person_id),
         {:ok, with_place, recorded} <- Event.set_place(event, place, acting_person_id) do
      store(events, with_place, recorded, acting_person_id)
    end
  end

  # The place it already has records nothing, and nothing changes. A
  # write may have committed since the read above, such as a publish
  # fixing its forum channel: read again, so the answer is never older
  # than the store, and ask the domain again, so a set that a cancel or
  # the marking as took place overtook is refused as one made after it
  # would be. A set of another place that committed in between leaves
  # this one ordered before it, answered with the event as stored. Events
  # are never deleted, so it is found.
  defp store(events, as_it_is, [], acting_person_id) do
    with {:ok, event} <- events.fetch(as_it_is.id),
         {:ok, _with_place, _recorded} <-
           Event.set_place(event, as_it_is.place, acting_person_id) do
      {:ok, event}
    end
  end

  defp store(events, with_place, recorded, acting_person_id) do
    case events.set_place(with_place, recorded) do
      {:ok, stored} -> {:ok, stored}
      {:error, :place_not_settable} -> as_it_is(events, with_place, acting_person_id)
    end
  end

  # A cancel or the marking as took place committed between the read
  # above and the write: read again, the set is refused as the event now
  # says. An event never leaves Cancelled or the statuses from Took place
  # on, so the domain refuses it. Events are never deleted, so it is
  # found; a repository that answered it missing would find no event to
  # set the place of either.
  defp as_it_is(events, with_place, acting_person_id) do
    case events.fetch(with_place.id) do
      {:ok, event} ->
        case Event.set_place(event, with_place.place, acting_person_id) do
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

  # The API's null is no place, as it answers one.
  defp place(nil), do: {:ok, nil}

  defp place(place) do
    case Place.new(place) do
      {:ok, place} -> {:ok, place}
      {:error, {:invalid, message}} -> {:error, {:invalid, [:place], message}}
    end
  end
end
