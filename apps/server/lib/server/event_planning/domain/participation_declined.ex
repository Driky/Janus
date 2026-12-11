defmodule Server.EventPlanning.Domain.ParticipationDeclined do
  @moduledoc """
  The domain event a decline records: the fact that a Person answered
  Can't make it to an event, and is Declined, a participant off its
  roster. It names the event and the Person by their IDs only; a consumer
  reads what it needs.
  """

  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.PersonId

  @enforce_keys [:event_id, :person_id]
  defstruct [:event_id, :person_id]

  @type t :: %__MODULE__{event_id: EventId.t(), person_id: PersonId.t()}
end
