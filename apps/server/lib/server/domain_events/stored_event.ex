defmodule Server.DomainEvents.StoredEvent do
  @moduledoc """
  A domain event as the outbox stores it, read back by a durable consumer
  such as the SSE stream: `transaction_id` (the ID of the transaction that
  recorded it), `sequence` (its order among the rows of the outbox),
  `event_id` (a UUIDv7, the same on every delivery), `event_version` (the
  Event version of a domain event about an Event, nil for one about no
  Event), `type` (its name on the wire), `occurred_at` and `payload`, the JSON object its
  `Server.DomainEvents.Contract` gave it, with string keys.

  `early` is true for a domain event `Server.DomainEvents.Feed` read
  before a domain event of the same Event with a lower Event version,
  which comes later in the outbox's order; false otherwise, and for one
  read any other way.

  Unlike `Server.DomainEvents.Published`, it carries no domain event struct:
  a reader of the outbox only has what the row holds. `about_event/1` reads
  from its payload the Event it is about, the one place that rule lives,
  for the stream's envelope and for the records that copy it.
  """

  @enforce_keys [
    :transaction_id,
    :sequence,
    :event_id,
    :event_version,
    :type,
    :occurred_at,
    :payload
  ]
  defstruct @enforce_keys ++ [early: false]

  @type t :: %__MODULE__{
          transaction_id: non_neg_integer(),
          sequence: pos_integer(),
          event_id: Ecto.UUID.t(),
          event_version: pos_integer() | nil,
          type: String.t(),
          occurred_at: DateTime.t(),
          payload: map(),
          early: boolean()
        }

  @doc """
  The Event a domain event's `payload` is about, its `event_id` as a UUID
  string, or nil for a payload about no Event. Every payload about an Event
  names its EventId `event_id`, as a UUID string (see the `*Data` schemas
  of `ServerWeb.Schemas`). Only the written form counts: `Ecto.UUID.cast/1`
  would take any 16 bytes as a raw UUID.
  """
  @spec about_event(map()) :: Ecto.UUID.t() | nil
  def about_event(%{"event_id" => event_id}) when byte_size(event_id) == 36 do
    case Ecto.UUID.cast(event_id) do
      {:ok, event_id} -> event_id
      :error -> nil
    end
  end

  def about_event(_payload), do: nil
end
