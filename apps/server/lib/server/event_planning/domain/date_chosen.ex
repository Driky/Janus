defmodule Server.EventPlanning.Domain.DateChosen do
  @moduledoc """
  The domain event the choice of a date option records: the fact that one
  date option of an event's date poll was chosen as the event's date, by
  one of its organizers, who picked it, or at the poll's deadline, its clear
  leader being auto-accepted. It names the event, the poll, the date option
  and the organizer by their IDs, with no organizer when nobody acted; the
  `EventScheduled` recorded after it carries the schedule.
  """

  alias Server.EventPlanning.Domain.DateOptionId
  alias Server.EventPlanning.Domain.DatePollId
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.PersonId

  @enforce_keys [:event_id, :date_poll_id, :option_id, :person_id]
  defstruct [:event_id, :date_poll_id, :option_id, :person_id]

  @type t :: %__MODULE__{
          event_id: EventId.t(),
          date_poll_id: DatePollId.t(),
          option_id: DateOptionId.t(),
          person_id: PersonId.t() | nil
        }
end
