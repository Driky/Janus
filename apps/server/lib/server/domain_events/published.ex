defmodule Server.DomainEvents.Published do
  @moduledoc """
  A domain event after its command committed, with the identity its outbox
  row gave it: `transaction_id` and `sequence` (together its position in
  the outbox, see `Server.DomainEvents.Position`), `event_id` (its envelope
  ID, a UUIDv7), `event_version` (the Event version of a domain event
  about an Event, nil for one about no Event), `type` and `occurred_at`.
  Handlers use `event_id` to tell a repeated delivery from a new domain
  event. `event` is the domain event itself.
  """

  alias Server.DomainEvents.Position

  @enforce_keys [
    :transaction_id,
    :sequence,
    :event_id,
    :event_version,
    :type,
    :occurred_at,
    :event
  ]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          transaction_id: non_neg_integer(),
          sequence: pos_integer(),
          event_id: Ecto.UUID.t(),
          event_version: pos_integer() | nil,
          type: String.t(),
          occurred_at: DateTime.t(),
          event: struct()
        }

  @doc """
  The domain event as a log line names it: its type, envelope ID and
  position, such as `NoteWritten 0193... at position 742-18`, the position
  written as the bot's log lines write it, so a line of one can be matched
  to the other's.
  """
  @spec describe(t()) :: String.t()
  def describe(%__MODULE__{} = published),
    do: "#{published.type} #{published.event_id} at position #{position(published)}"

  @doc """
  The domain event as telemetry metadata names it: its `type`, `event_id`,
  `transaction_id` and `sequence`.
  """
  @spec metadata(t()) :: %{
          type: String.t(),
          event_id: Ecto.UUID.t(),
          transaction_id: non_neg_integer(),
          sequence: pos_integer()
        }
  def metadata(%__MODULE__{} = published),
    do: Map.take(published, [:type, :event_id, :transaction_id, :sequence])

  defp position(published), do: Position.to_string(Position.of(published))
end
