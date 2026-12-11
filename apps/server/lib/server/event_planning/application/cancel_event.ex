defmodule Server.EventPlanning.Application.CancelEvent do
  @moduledoc """
  Cancels an event, for one of its organizers: it is off. It records
  `EventCancelled` in the same transaction, which the bot reads from the
  domain event stream to draw the event's forum post as cancelled.
  """

  alias Server.EventPlanning.Domain.Event
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.PersonId

  @typedoc "The event to cancel, and the acting Person."
  @type input :: %{event_id: String.t(), acting_person_id: String.t()}

  @doc """
  Runs the use case with `events`, an implementation of
  `Server.EventPlanning.Domain.EventRepository`.
  """
  @spec run(module(), input()) :: {:ok, Event.t()} | {:error, :not_found | :not_an_organizer}
  def run(events, input) do
    acting_person_id = PersonId.new!(input.acting_person_id)

    with {:ok, event_id} <- event_id(input.event_id),
         {:ok, event} <- events.fetch(event_id),
         :ok <- may_see(event, acting_person_id),
         {:ok, cancelled, recorded} <- Event.cancel(event, acting_person_id),
         :ok <- events.cancel(cancelled, recorded) do
      {:ok, cancelled}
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
