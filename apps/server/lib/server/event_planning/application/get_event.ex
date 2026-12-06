defmodule Server.EventPlanning.Application.GetEvent do
  @moduledoc """
  Reads an event as a reader may see it: a Person, or nobody, for a reader
  acting for no Person, such as the bot's domain event handlers.

  Whether the acting Person exists is not checked here: the web layer asks
  the Identity and Access context before it calls this use case.
  """

  alias Server.EventPlanning.Domain.Event
  alias Server.EventPlanning.Domain.EventId

  @type input :: %{event_id: String.t(), acting_person_id: String.t() | nil}

  @doc """
  Runs the use case with `events`, an implementation of
  `Server.EventPlanning.Domain.EventRepository`.
  """
  @spec run(module(), input()) :: {:ok, Event.t()} | {:error, :not_found}
  def run(events, %{event_id: event_id, acting_person_id: _acting_person_id}) do
    events.fetch(EventId.new!(event_id))
  end
end
