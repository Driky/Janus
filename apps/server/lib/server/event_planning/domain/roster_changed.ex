defmodule Server.EventPlanning.Domain.RosterChanged do
  @moduledoc """
  The domain event every change to an event's roster records: a Person
  joined it or left it, or a participant on it went from Interested to
  Going or back. It names the event by its ID only; a consumer reloads
  the roster it needs.

  It is recorded in the same transaction as the domain event of the
  change itself, after it, so a consumer of the outbox reads the fact
  before the roster change it caused (see
  `Server.EventPlanning.Domain.Participation`).
  """

  alias Server.EventPlanning.Domain.EventId

  @enforce_keys [:event_id]
  defstruct [:event_id]

  @type t :: %__MODULE__{event_id: EventId.t()}
end
