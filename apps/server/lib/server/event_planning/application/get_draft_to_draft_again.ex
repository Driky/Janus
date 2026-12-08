defmodule Server.EventPlanning.Application.GetDraftToDraftAgain do
  @moduledoc """
  Reads the draft an organizer drafts again from: a draft whose start has
  passed cannot be published, and its start cannot be changed yet, so the
  organizer drafts a new event, its form prefilled from this one.

  It is refused in this order: an event the acting Person may not see is
  not found (`:not_found`), as for any read; then one that is not a draft
  (`:not_a_draft`), already published or cancelled; then a draft the
  acting Person does not organize is not found. Only a draft's organizers
  draft again from it, whatever their role in its Discord server.

  Seeing an event and drafting again from it are two rules, which agree
  today since a draft is seen by its organizers only. Both are checked, so
  that a wider rule for seeing an event cannot let anyone else draft again
  from a draft, and a narrower one cannot reveal an event they may not see
  through `:not_a_draft`.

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
         :ok <- visible(event, acting_person_id),
         :ok <- draft(event),
         :ok <- organized_by(event, acting_person_id) do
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

  # An event the acting Person may not see answers as a missing event
  # would: telling them apart would reveal it.
  defp visible(event, acting_person_id) do
    if Event.visible_to?(event, acting_person_id), do: :ok, else: {:error, :not_found}
  end

  defp draft(%Event{status: :draft}), do: :ok
  defp draft(%Event{}), do: {:error, :not_a_draft}

  # Anyone but its organizers gets what a missing event gets, as for one
  # they may not see.
  defp organized_by(event, acting_person_id) do
    if Event.organizer?(event, acting_person_id), do: :ok, else: {:error, :not_found}
  end
end
