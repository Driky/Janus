defmodule Server.EventPlanning.Domain.EventDrafted do
  @moduledoc """
  The domain event an organizer's drafting of an event records: the fact
  that the event exists, as a draft private to its organizers. It names
  the event by its ID only; a consumer reads what it needs.
  """

  alias Server.EventPlanning.Domain.EventId

  @enforce_keys [:event_id]
  defstruct [:event_id]

  @type t :: %__MODULE__{event_id: EventId.t()}
end
