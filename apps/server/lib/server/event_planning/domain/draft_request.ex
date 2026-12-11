defmodule Server.EventPlanning.Domain.DraftRequest do
  @moduledoc """
  A request that drafted an event, kept under the idempotency key the
  acting Person's client gave it, so a retry of it drafts nothing more and
  gets the event the first one drafted.

  It keeps what was asked, as asked: the Discord server, the title,
  description and mode as sent, the schedule as the start's UTC
  instant, the zone's name and the duration, so the same local start in
  the same zone compares equal however the event changes later, and the
  EventId of the draft it drafted again from, nil for a new event. A call
  for interest with no date yet states no schedule, and keeps all three
  nil. Keys are kept for good, one per draft.
  """

  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.IdempotencyKey
  alias Server.EventPlanning.Domain.PersonId

  @enforce_keys [
    :acting_person_id,
    :idempotency_key,
    :event_id,
    :discord_server_id,
    :title,
    :description,
    :mode,
    :starts_at,
    :time_zone,
    :duration_minutes,
    :drafted_again_from
  ]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          acting_person_id: PersonId.t(),
          idempotency_key: IdempotencyKey.t(),
          event_id: EventId.t(),
          discord_server_id: String.t(),
          title: String.t(),
          description: String.t(),
          mode: String.t(),
          starts_at: DateTime.t() | nil,
          time_zone: String.t() | nil,
          duration_minutes: integer() | nil,
          drafted_again_from: String.t() | nil
        }

  @doc """
  Whether `other` asks for what `request` asked for, whatever event each
  would draft.
  """
  @spec same_request?(t(), t()) :: boolean()
  def same_request?(%__MODULE__{} = request, %__MODULE__{} = other),
    do: asked(request) == asked(other)

  defp asked(request), do: Map.delete(request, :event_id)
end
