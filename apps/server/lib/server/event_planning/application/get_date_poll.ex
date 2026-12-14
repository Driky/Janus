defmodule Server.EventPlanning.Application.GetDatePoll do
  @moduledoc """
  Reads an event's current date poll, the one opened last, open or
  closed, as a reader may see its event: a Person, or nobody, for a
  reader acting for no Person, such as the bot's domain event handlers.
  The event is found as `Server.EventPlanning.Application.GetEvent` finds
  it: a draft the reader may not see is answered as a missing event
  (`:event_not_found`), which is told apart from an event the reader may
  see on which no poll was ever opened (`:no_poll`).

  Whether the acting Person exists is not checked here: the web layer asks
  the Identity and Access context before it calls this use case.
  """

  alias Server.EventPlanning.Application.GetEvent
  alias Server.EventPlanning.Domain.DatePoll

  @type input :: %{event_id: String.t(), acting_person_id: String.t() | nil}

  @doc """
  Runs the use case with `events`, an implementation of
  `Server.EventPlanning.Domain.EventRepository`, and `polls`, one of
  `Server.EventPlanning.Domain.DatePollRepository`.
  """
  @spec run(module(), module(), input()) ::
          {:ok, DatePoll.t()} | {:error, :event_not_found | :no_poll}
  def run(events, polls, input) do
    case GetEvent.run(events, input) do
      {:ok, event} -> current(polls, event.id)
      {:error, :not_found} -> {:error, :event_not_found}
    end
  end

  defp current(polls, event_id) do
    case polls.current(event_id) do
      {:ok, poll} -> {:ok, poll}
      {:error, :not_found} -> {:error, :no_poll}
    end
  end
end
