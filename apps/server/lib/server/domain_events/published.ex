defmodule Server.DomainEvents.Published do
  @moduledoc """
  A domain event after its command committed, with the identity its outbox
  row gave it: `transaction_id` and `sequence` (together its position in
  the outbox, see `Server.DomainEvents.Position`), `event_id` (a
  UUIDv7), `type` and `occurred_at`. Handlers use `event_id` to tell a
  repeated delivery from a new event. `event` is the domain event itself.
  """

  @enforce_keys [:transaction_id, :sequence, :event_id, :type, :occurred_at, :event]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          transaction_id: non_neg_integer(),
          sequence: pos_integer(),
          event_id: Ecto.UUID.t(),
          type: String.t(),
          occurred_at: DateTime.t(),
          event: struct()
        }
end
