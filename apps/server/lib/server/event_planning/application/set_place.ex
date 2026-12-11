defmodule Server.EventPlanning.Application.SetPlace do
  @moduledoc """
  Sets the place of an event, for one of its organizers, recording
  `PlaceSet` in the same transaction.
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
      :ok = events.set_place(with_place, recorded)
      {:ok, with_place}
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
