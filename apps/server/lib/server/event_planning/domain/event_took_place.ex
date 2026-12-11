defmodule Server.EventPlanning.Domain.EventTookPlace do
  @moduledoc """
  The domain event the marking of an event as took place records: the
  fact that it is over, its end, the start plus the duration, having
  passed. The scheduler marks it; no Person acts. It names the event by
  its ID only; a consumer reads what it needs.
  """

  alias Server.EventPlanning.Domain.EventId

  @enforce_keys [:event_id]
  defstruct [:event_id]

  @type t :: %__MODULE__{event_id: EventId.t()}
end
