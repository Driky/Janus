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

  @doc """
  Runs the use case with `events`, an implementation of
  `Server.EventPlanning.Domain.EventRepository`.
  """
  @spec run(module(), input()) :: {:ok, Event.t()}
  def run(events, input) do
    acting_person_id = PersonId.new!(input.acting_person_id)
    {:ok, event} = events.fetch(EventId.new!(input.event_id))
    {:ok, place} = place(input.place)
    {:ok, with_place, recorded} = Event.set_place(event, place, acting_person_id)
    :ok = events.set_place(with_place, recorded)
    {:ok, with_place}
  end

  # The API's null is no place, as it answers one.
  defp place(nil), do: {:ok, nil}
  defp place(place), do: Place.new(place)
end
