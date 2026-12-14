defmodule Server.EventPlanning.Domain.AvailabilitySubmitted do
  @moduledoc """
  The domain event of the first ballot a participant on the event's
  roster cast in its open date poll. It is about the event: it names the
  event, the poll and the participant who voted, by their IDs; a consumer
  reads the ballot and the tally from the poll.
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
