defmodule Server.EventPlanning.Domain.DatePollBumpDue do
  @moduledoc """
  The domain event the scheduler records when a bump of an open date poll
  is due, at one of its bump instants
  (`Server.EventPlanning.Domain.DatePoll.bump/2`): the bot then reminds the
  participants on the roster who have no ballot yet. It is about the event:
  it names the event and the poll by their IDs; a consumer reads what else
  it needs, as it is then.
  """

  alias Server.EventPlanning.Domain.DatePollId
  alias Server.EventPlanning.Domain.EventId

  @enforce_keys [:event_id, :date_poll_id]
  defstruct [:event_id, :date_poll_id]

  @type t :: %__MODULE__{event_id: EventId.t(), date_poll_id: DatePollId.t()}
end
