defmodule Server.EventPlanning.Application.GetDraftToDraftAgain do
  @moduledoc """
  Reads the draft an organizer drafts again from: a draft whose start has
  passed cannot be published, and its start cannot be changed yet, so the
  organizer drafts a new event, its form prefilled from this one.

  It is refused in this order: an event the acting Person may not see is
  not found (`:not_found`), as for any read; then one that is not a draft
  (`:not_a_draft`), already published or cancelled, which every reader
  sees; a draft is seen by its organizers only, so one the acting Person
  does not organize is not found. Only a draft's organizers draft again
  from it, whatever their role in its Discord server.

  Whether the acting Person exists is not checked here: the web layer asks
  the Identity and Access context for them first, so the acting Person's
  ID is trusted to be a PersonId.
  """

  alias Server.EventPlanning.Domain.Event
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.PersonId

  @typedoc "The draft to draft again from, and the acting Person."
  @type input :: %{event_id: String.t(), acting_person_id: String.t()}

  @doc """
  Runs the use case with `events`, an implementation of
  `Server.EventPlanning.Domain.EventRepository`.
  """
  @spec run(module(), input()) :: {:ok, Event.t()} | {:error, :not_found | :not_a_draft}
  def run(events, %{event_id: event_id, acting_person_id: acting_person_id}) do
    acting_person_id = PersonId.new!(acting_person_id)

    with {:ok, event_id} <- event_id(event_id),
         {:ok, event} <- events.fetch(event_id),
         :ok <- may_see(event, acting_person_id),
         :ok <- draft(event) do
      {:ok, event}
    end
  end

  # No event has an ID that is no EventId.
  defp event_id(event_id) do
    case EventId.new(event_id) do
      {:ok, event_id} -> {:ok, event_id}
      {:error, {:invalid, _message}} -> {:error, :not_found}
    end
  end

  # A draft is private to its organizers: anyone else gets what a missing
  # event gets, since telling them apart would reveal the draft.
  defp may_see(%Event{status: :draft} = event, acting_person_id) do
    if Event.organizer?(event, acting_person_id), do: :ok, else: {:error, :not_found}
  end

  # Every reader sees a published event: it is refused as not a draft.
  defp may_see(%Event{}, _acting_person_id), do: :ok

  defp draft(%Event{status: :draft}), do: :ok
  defp draft(%Event{}), do: {:error, :not_a_draft}
end
