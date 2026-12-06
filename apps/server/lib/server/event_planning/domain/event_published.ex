defmodule Server.EventPlanning.Domain.EventPublished do
  @moduledoc """
  The domain event the publishing of a draft records: the fact that the
  event is visible to everyone and is to be posted in its forum. It names
  the event by its ID only; a consumer reads what it needs.
  """

  alias Server.EventPlanning.Domain.EventId

  @enforce_keys [:event_id]
  defstruct [:event_id]

  @type t :: %__MODULE__{event_id: EventId.t()}
end
