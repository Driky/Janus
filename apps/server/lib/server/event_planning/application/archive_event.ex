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

  An archiving is refused, recording nothing, for an ID no event has, or
  one that is no EventId (`:not_found`) and for an event that did not take place
  (`:not_took_place`). An event done already is answered so
  (`:already_done`), recording nothing, so the policy that runs again
  after a crash, a replay or a reset checkpoint is harmless.

  The repository stores the archiving only while the stored event still
  took place, in one conditional statement: of two archivings at once
  (two servers side by side during a rolling deploy, a replay), the
  second finds the event done, records nothing, reads it again and is
  answered as done already.
  """

  alias Server.EventPlanning.Domain.Event
  alias Server.EventPlanning.Domain.EventId

  @typedoc "The event to archive."
  @type input :: %{event_id: String.t()}

  @typedoc """
  Why an archiving was refused: no event has the ID (`:not_found`), or
  the event did not take place (`:not_took_place`).
  """
  @type error :: :not_found | :not_took_place

  @doc """
  Runs the use case with `events`, an implementation of
  `Server.EventPlanning.Domain.EventRepository`.
  """
  @spec run(module(), input()) :: {:ok, :archived | :already_done} | {:error, error()}
  def run(events, input) do
    with {:ok, event_id} <- event_id(input.event_id),
         {:ok, event} <- events.fetch(event_id),
         {:ok, archived, recorded} <- Event.archive(event) do
      store(events, archived, recorded)
    end
  end

  # No event has an ID that is no EventId.
  defp event_id(event_id) do
    case EventId.new(event_id) do
      {:ok, event_id} -> {:ok, event_id}
      {:error, {:invalid, _message}} -> {:error, :not_found}
    end
  end

  # An event done already records nothing, and nothing changes.
  defp store(_events, _archived, []), do: {:ok, :already_done}

  defp store(events, archived, recorded) do
    case events.archive(archived, recorded) do
      :ok -> {:ok, :archived}
      {:error, :not_took_place} -> as_it_is(events, archived.id)
    end
  end

  # Another archiving stored its own first, between the read above and the
  # write: read again, the archiving is answered as the event now says,
  # recording nothing. Events are never deleted, so it is found; a
  # repository that answered it missing would find no event to archive
  # either.
  defp as_it_is(events, event_id) do
    with {:ok, event} <- events.fetch(event_id) do
      case Event.archive(event) do
        {:ok, _as_it_is, []} -> {:ok, :already_done}
        {:error, reason} -> {:error, reason}
      end
    end
  end
end
