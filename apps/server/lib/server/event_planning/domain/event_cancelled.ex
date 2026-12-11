defmodule Server.EventPlanning.Domain.EventCancelled do
  @moduledoc """
  The domain event the cancelling of an event records: the fact that it
  is off, before it took place. It names the event and the organizer who
  cancelled it by their IDs only; a consumer reads what it needs.
  """

  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.PersonId

  @enforce_keys [:event_id, :person_id]
  defstruct [:event_id, :person_id]

  @type t :: %__MODULE__{event_id: EventId.t(), person_id: PersonId.t()}
end
