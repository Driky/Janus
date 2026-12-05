defmodule Server.DomainEvents.StoredEvent do
  @moduledoc """
  A domain event as the outbox stores it, read back by a durable consumer
  such as the SSE stream: `sequence` (its position in the outbox),
  `event_id` (a UUIDv7, the same on every delivery), `type` (its name on the
  wire), `occurred_at` and `payload`, the JSON object its
  `Server.DomainEvents.Contract` gave it, with string keys.

  Unlike `Server.DomainEvents.Published`, it carries no domain event struct:
  a reader of the outbox only has what the row holds.
  """

  @enforce_keys [:sequence, :event_id, :type, :occurred_at, :payload]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          sequence: pos_integer(),
          event_id: Ecto.UUID.t(),
          type: String.t(),
          occurred_at: DateTime.t(),
          payload: map()
        }
end
