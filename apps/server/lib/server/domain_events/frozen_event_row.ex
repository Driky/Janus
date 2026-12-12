defmodule Server.DomainEvents.FrozenEventRow do
  @moduledoc """
  A row of `domain_events.frozen_events`: one Event whose domain events one
  consumer holds back, since a critical handler of that consumer failed on
  one of them, with the retries of its head and whether a Janus admin was
  alerted. Read and written through `Server.DomainEvents.FrozenEvents`
  only.

  `status` is `"frozen"` while the consumer holds the Event's stream
  messages back, and `"resumed"` once the last of them was replayed or
  dismissed (`resumed_at`); a resumed record stays for the audit trail. At
  most one record per consumer and Event is frozen. `retries` counts the
  automatic retries of the current head, `next_retry_at` is when the next
  is due (nil while one is replaying), `retry_asked_at` when a consumer
  asked for that next retry now (nil once the retry job asked for its
  replay, which is then no automatic retry), `alerted_at` when the Janus
  admin was alerted, `last_error` the error of the last failed replay, and
  `resume_sent_at` when the consumer's stream sent the resume notice.

  `critical_failure_at` is when the freeze became a critical failure, the
  alert's clock: the Janus admin is alerted once it is `:alert_after`
  old. It is the freeze's `frozen_at` for an Event frozen after a critical
  failure, the instant the cause turned `"critical_failure"` for one
  frozen for order first, and none while the cause is `"out_of_order"`;
  once set it never moves (a check on the table holds it set exactly
  when the cause is `"critical_failure"`).

  `cause` says why it is frozen: `"critical_failure"`, a critical handler
  of the consumer failed on its head, or `"out_of_order"`, the consumer met
  an early stream message of it (one read before a stream message of the
  Event with a lower Event version), held back until the lower versions
  are dealt with. A failed replay of an Event frozen for order turns its
  cause into `"critical_failure"`.
  """

  use Ecto.Schema

  @schema_prefix "domain_events"
  schema "frozen_events" do
    field :consumer, :string
    field :event_id, Ecto.UUID
    field :status, :string
    field :cause, :string
    field :frozen_at, :utc_datetime_usec
    field :critical_failure_at, :utc_datetime_usec
    field :resumed_at, :utc_datetime_usec
    field :retries, :integer, default: 0
    field :next_retry_at, :utc_datetime_usec
    field :retry_asked_at, :utc_datetime_usec
    field :alerted_at, :utc_datetime_usec
    field :last_error, :string
    field :resume_sent_at, :utc_datetime_usec
    field :updated_at, :utc_datetime_usec
  end

  @type t :: %__MODULE__{}
end
