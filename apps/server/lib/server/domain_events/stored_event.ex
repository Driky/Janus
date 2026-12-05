defmodule Server.DomainEvents.StoredEvent do
  @moduledoc """
  A domain event as the outbox stores it, read back by a durable consumer
  such as the SSE stream: `transaction_id` (the ID of the transaction that
  recorded it), `sequence` (its order among the rows of the outbox),
  `event_id` (a UUIDv7, the same on every delivery), `type` (its name on the
  wire), `occurred_at` and `payload`, the JSON object its
  `Server.DomainEvents.Contract` gave it, with string keys.

  Unlike `Server.DomainEvents.Published`, it carries no domain event struct:
  a reader of the outbox only has what the row holds.
  """

  @enforce_keys [:transaction_id, :sequence, :event_id, :type, :occurred_at, :payload]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          transaction_id: non_neg_integer(),
          sequence: pos_integer(),
          event_id: Ecto.UUID.t(),
          type: String.t(),
          occurred_at: DateTime.t(),
          payload: map()
        }
end
