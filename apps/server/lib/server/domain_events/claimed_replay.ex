defmodule Server.DomainEvents.ClaimedReplay do
  @moduledoc """
  A replay of a parked stream message that a consumer's stream claimed to
  send (`Server.DomainEvents.ParkedStreamMessages.claim_replays/2`): the
  outbox row to hand on again, `event`, and `replay`, the record's count of
  replays when the stream claimed it, which numbers this replay. The
  consumer echoes the number with the replay's outcome, so the outcome of
  an earlier replay never settles a newer one.
  """

  alias Server.DomainEvents.StoredEvent

  @enforce_keys [:event, :replay]
  defstruct @enforce_keys

  @type t :: %__MODULE__{event: StoredEvent.t(), replay: pos_integer()}
end
