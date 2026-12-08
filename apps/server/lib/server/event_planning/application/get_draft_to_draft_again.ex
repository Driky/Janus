defmodule Server.EventPlanning.Application.GetDraftToDraftAgain do
  @moduledoc """
  Reads the draft an organizer drafts again from: a draft whose start has
  passed cannot be published, and its start cannot be changed yet, so the
  organizer drafts a new event, its form prefilled from this one.
  """

  alias Server.EventPlanning.Domain.Event
  alias Server.EventPlanning.Domain.EventId

  @typedoc "The draft to draft again from, and the acting Person."
  @type input :: %{event_id: String.t(), acting_person_id: String.t()}

  @doc """
  Runs the use case with `events`, an implementation of
  `Server.EventPlanning.Domain.EventRepository`.
  """
  @spec run(module(), input()) :: {:ok, Event.t()} | {:error, :not_found}
  def run(events, %{event_id: event_id}) do
    events.fetch(EventId.new!(event_id))
  end
end
