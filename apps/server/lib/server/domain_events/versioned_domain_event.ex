defmodule Server.DomainEvents.VersionedDomainEvent do
  @moduledoc """
  A domain event about an Event, with the Event version it produced: what a
  command's work returns to `Server.DomainEvents.transact/2` for each
  domain event about an Event, so its outbox row carries the version.

  The Event version counts the domain events recorded about the Event: the
  command that records them advances the version on the Event's row, in
  its transaction, by one per domain event, and its domain events take the
  consecutive versions in recorded order. The version stays out of the
  domain event and its payload: the store keeps it, and the envelope
  carries it as `event_version`. A domain event about no Event comes bare,
  never wrapped.
  """

  @enforce_keys [:domain_event, :event_version]
  defstruct @enforce_keys

  @type t :: %__MODULE__{domain_event: struct(), event_version: pos_integer()}

  @doc "Pairs `domain_event` with the Event version it produced."
  @spec new(struct(), pos_integer()) :: t()
  def new(domain_event, event_version)
      when is_struct(domain_event) and is_integer(event_version) and event_version > 0,
      do: %__MODULE__{domain_event: domain_event, event_version: event_version}
end
