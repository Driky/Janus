defmodule Server.EventPlanning.Application.GetEvent do
  @moduledoc """
  Reads an event as a reader may see it: a Person, or nobody, for a reader
  acting for no Person, such as the bot's domain event handlers.

  Whether the acting Person exists is not checked here: the web layer asks
  the Identity and Access context before it calls this use case, so the
  acting Person's ID is trusted to be a PersonId.
  """

  alias Server.EventPlanning.Domain.Event
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.PersonId

  @type input :: %{event_id: String.t(), acting_person_id: String.t() | nil}

  @doc """
  Runs the use case with `events`, an implementation of
  `Server.EventPlanning.Domain.EventRepository`.
  """
  @spec run(module(), input()) :: {:ok, Event.t()} | {:error, :not_found}
  def run(events, %{event_id: event_id, acting_person_id: acting_person_id}) do
    reader = if acting_person_id, do: PersonId.new!(acting_person_id)

    with {:ok, event_id} <- event_id(event_id),
         {:ok, event} <- events.fetch(event_id) do
      # A draft the reader may not see answers as a missing event would:
      # telling them apart would reveal it.
      if Event.visible_to?(event, reader), do: {:ok, event}, else: {:error, :not_found}
    end
  end

  # No event has an ID that is no EventId.
  defp event_id(event_id) do
    case EventId.new(event_id) do
      {:ok, event_id} -> {:ok, event_id}
      {:error, {:invalid, _message}} -> {:error, :not_found}
    end
  end
end
