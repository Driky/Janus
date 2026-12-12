defmodule Server.EventPlanning.Domain.EventRescheduled do
  @moduledoc """
  The domain event a reschedule records: the fact that one of the
  organizers of a scheduled event moved its date. It names the event and
  the organizer by their IDs, and carries the schedule set and the one it
  replaced, so the history keeps the date the event had, and the PersonIds
  of the participants who were Going: a confirmation was for the old date,
  so the reschedule turned each of them back to Interested, and the
  history keeps who had confirmed. A consumer reads what else it needs.
  """

  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.PersonId
  alias Server.EventPlanning.Domain.Schedule

  @enforce_keys [:event_id, :person_id, :schedule, :previous_schedule, :going_cleared_person_ids]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          event_id: EventId.t(),
          person_id: PersonId.t(),
          schedule: Schedule.t(),
          previous_schedule: Schedule.t(),
          going_cleared_person_ids: [PersonId.t()]
        }
end
