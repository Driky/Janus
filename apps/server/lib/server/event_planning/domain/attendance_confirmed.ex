defmodule Server.EventPlanning.Domain.AttendanceConfirmed do
  @moduledoc """
  The domain event a confirmation of attendance records: the fact that a
  participant on an event's roster is Going, an attendee counted in its
  headcount and its cost splits. It names the event and the Person by
  their IDs only; a consumer reads what it needs.
  """

  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.PersonId

  @enforce_keys [:event_id, :person_id]
  defstruct [:event_id, :person_id]

  @type t :: %__MODULE__{event_id: EventId.t(), person_id: PersonId.t()}
end
