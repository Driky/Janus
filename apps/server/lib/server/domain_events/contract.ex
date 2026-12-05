defprotocol Server.DomainEvents.Contract do
  @moduledoc """
  Maps a domain event to its outbox row: the explicit mapping from a
  context's domain event to the event other processes read.

  A Domain layer may depend on nothing, so its event structs cannot
  implement anything themselves. Each context implements this protocol for
  its events in its Infrastructure layer. An event with no implementation
  falls back to `Server.DomainEvents.Contract.Any`, which raises, so the
  command that recorded it rolls back.
  """

  @fallback_to_any true

  @doc """
  The event's type as it appears on the wire, in PascalCase and the past
  tense, such as `EventCancelled`.
  """
  @spec type(t()) :: String.t()
  def type(event)

  @doc """
  The event's facts as a map that encodes to a JSON object: IDs and plain
  values only, never a struct of the domain, and no transport details.
  """
  @spec payload(t()) :: map()
  def payload(event)
end
