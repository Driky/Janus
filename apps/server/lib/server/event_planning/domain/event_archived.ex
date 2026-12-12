defmodule Server.EventPlanning.Domain.EventArchived do
  @moduledoc """
  The domain event the archiving of an event records: the fact that it is
  Done, over for good, its post to be closed and locked. An event that took
  place with no expenses is archived by the scheduler's archiving job once
  its archiving delay has passed; no Person acts. It names the event by its
  ID only; a consumer reads what it needs.
  """

  alias Server.EventPlanning.Domain.EventId

  @enforce_keys [:event_id]
  defstruct [:event_id]

  @type t :: %__MODULE__{event_id: EventId.t()}
end
