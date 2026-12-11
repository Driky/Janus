defmodule Server.DomainEvents.ParkedStreamMessageRow do
  @moduledoc """
  A row of `domain_events.parked_stream_messages`: a stream message one
  consumer moved past without handling it, with what the outbox row said
  at park time (its type, envelope ID, the Event it is about and its Event
  version) and what the Janus admin did with it since. Read and
  written through `Server.DomainEvents.ParkedStreamMessages` only.

  `reason` says why: `"crash"`, the consumer's stream process crashed on
  it too many times in a row, `crashes` of them, the last with `error`;
  `"held"`, the consumer holds it back because the Event it is about is
  frozen (`frozen_event_id`, see `Server.DomainEvents.FrozenEvents`).
  `crashes` is required on a crash record, and present on a held one only
  when the consumer's stream crashed on it too many times in a row (it
  stays held, in its frozen Event's queue, while that Event is frozen; once
  it resumed, such a crash makes it a crash record), with the last crash's
  `error`;
  otherwise only the held one a critical handler failed on has an
  `error`.

  `status` is `"open"` once parked, `"replaying"` once a Janus admin asked
  for a replay, until the consumer reports its outcome, `"replayed"` once
  a replay was handled and `"dismissed"` once a Janus admin dismissed it;
  the last two are closed, with `closed_at` set.
  """

  use Ecto.Schema

  @schema_prefix "domain_events"
  schema "parked_stream_messages" do
    field :consumer, :string
    field :transaction_id, :integer
    field :sequence, :integer
    field :envelope_id, Ecto.UUID
    field :type, :string
    field :event_id, Ecto.UUID
    field :event_version, :integer
    field :reason, :string, default: "crash"
    field :frozen_event_id, :integer
    field :error, :string
    field :crashes, :integer
    field :parked_at, :utc_datetime_usec
    field :status, :string
    field :replays, :integer, default: 0
    field :replay_requested_at, :utc_datetime_usec
    field :replay_requested_by, :string
    field :replay_sent_at, :utc_datetime_usec
    field :last_replay_error, :string
    field :dismissed_by, :string
    field :dismissal_reason, :string
    field :closed_at, :utc_datetime_usec
    field :updated_at, :utc_datetime_usec

    # Not stored: set by ParkedStreamMessages.replay/4 alone, to when the
    # replay it asked for again had been sent, with no outcome yet, or nil.
    field :unanswered_replay_sent_at, :utc_datetime_usec, virtual: true
  end

  @type t :: %__MODULE__{}
end
