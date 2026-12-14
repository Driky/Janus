defmodule Server.EventPlanning.Domain.DatePollOpened do
  @moduledoc """
  The domain event the opening of a date poll records: the fact that one
  of an event's organizers opened a poll on it, which made it Picking a
  date. It is about the event: it names the event, the poll opened, its
  current poll from then on, and the organizer who opened it, by their
  IDs; a consumer reads what else it needs.
  """

  alias Server.EventPlanning.Domain.DatePollId
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.PersonId

  @enforce_keys [:event_id, :date_poll_id, :person_id]
  defstruct [:event_id, :date_poll_id, :person_id]

  @type t :: %__MODULE__{
          event_id: EventId.t(),
          date_poll_id: DatePollId.t(),
          person_id: PersonId.t()
        }
end
