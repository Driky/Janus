defmodule Server.EventPlanning.Domain.DatePollClosed do
  @moduledoc """
  The domain event the closing of a date poll records: the fact that an
  event's poll closed, once and for good, and why, by whichever came
  first (`t:Server.EventPlanning.Domain.DatePoll.closed_reason/0`). It is
  about the event: it names the event and the poll by their IDs; a
  consumer reads what else it needs.
  """

  alias Server.EventPlanning.Domain.DatePoll
  alias Server.EventPlanning.Domain.DatePollId
  alias Server.EventPlanning.Domain.EventId

  @enforce_keys [:event_id, :date_poll_id, :reason]
  defstruct [:event_id, :date_poll_id, :reason]

  @type t :: %__MODULE__{
          event_id: EventId.t(),
          date_poll_id: DatePollId.t(),
          reason: DatePoll.closed_reason()
        }
end
