defmodule Server.EventPlanning.Domain.EventScheduled do
  @moduledoc """
  The domain event the setting of an event's date records: the fact that
  its date was fixed for good, which made it Scheduled, by one of its
  organizers, who set or picked it, or at the deadline of its date poll,
  the clear leader being auto-accepted. It names the event and the organizer
  by their IDs, with no organizer when nobody acted, and carries the
  schedule set; a consumer reads what else it needs.
  """

  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.PersonId
  alias Server.EventPlanning.Domain.Schedule

  @enforce_keys [:event_id, :person_id, :schedule]
  defstruct [:event_id, :person_id, :schedule]

  @type t :: %__MODULE__{
          event_id: EventId.t(),
          person_id: PersonId.t() | nil,
          schedule: Schedule.t()
        }
end
