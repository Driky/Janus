defmodule Server.DomainEvents.Published do
  @moduledoc """
  A domain event after its command committed, with the identity its outbox
  row gave it: `sequence` (its position in the outbox), `event_id` (a
  UUIDv7), `type` and `occurred_at`. Handlers use `event_id` to tell a
  repeated delivery from a new event. `event` is the domain event itself.
  """

  @enforce_keys [:sequence, :event_id, :type, :occurred_at, :event]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          sequence: pos_integer(),
          event_id: Ecto.UUID.t(),
          type: String.t(),
          occurred_at: DateTime.t(),
          event: struct()
        }
end
