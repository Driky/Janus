defmodule Server.EventPlanning.Application.ArchiveEvent do
  @moduledoc """
  Archives an event that took place with no expenses, for the server's
  policy that reacts to `EventTookPlace`: no Person acts. The event becomes
  Done and records `EventArchived` in the same transaction, by
  `Server.EventPlanning.Domain.Event.archive/1`, from which the bot gives
  its post the Done tag, then closes and locks it.

  "With no expenses": the Expenses and Settlement context is not built
  yet, so no expense is ever recorded and every event that took place has
  none. This use case therefore archives every event that took place, and
  checks no ledger. The story that records expenses adds the condition: an
  event that took place with expenses goes on to Settling up instead.
  """

  alias Server.EventPlanning.Domain.Event
  alias Server.EventPlanning.Domain.EventId

  @typedoc "The event to archive."
  @type input :: %{event_id: String.t()}

  @doc """
  Runs the use case with `events`, an implementation of
  `Server.EventPlanning.Domain.EventRepository`.
  """
  @spec run(module(), input()) :: {:ok, :archived | :already_done}
  def run(events, input) do
    {:ok, event} = events.fetch(EventId.new!(input.event_id))
    {:ok, archived, recorded} = Event.archive(event)
    store(events, archived, recorded)
  end

  # An event done already records nothing, and nothing changes.
  defp store(_events, _archived, []), do: {:ok, :already_done}

  defp store(events, archived, recorded) do
    :ok = events.archive(archived, recorded)
    {:ok, :archived}
  end
end
