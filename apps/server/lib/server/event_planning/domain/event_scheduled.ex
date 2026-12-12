defmodule Server.EventPlanning.Domain.EventScheduled do
  @moduledoc """
  The domain event the setting of an event's date records: the fact that
  one of its organizers fixed its date for good, which made it Scheduled.
  It names the event and the organizer who set the date by their IDs, and
  carries the schedule set; a consumer reads what else it needs.
  """

  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.PersonId
  alias Server.EventPlanning.Domain.Schedule

  @enforce_keys [:event_id, :person_id, :schedule]
  defstruct [:event_id, :person_id, :schedule]

  @type t :: %__MODULE__{event_id: EventId.t(), person_id: PersonId.t(), schedule: Schedule.t()}
end
