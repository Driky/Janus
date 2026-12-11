defmodule Server.EventPlanning.Domain.EventDrafted do
  @moduledoc """
  The domain event an organizer's drafting of an event records: the fact
  that the event exists, as a draft private to its organizers, in the
  mode it was drafted in (a fixed date, or a call for interest). It names
  the event by its ID; a consumer reads the rest of what it needs.
  """

  alias Server.EventPlanning.Domain.Event
  alias Server.EventPlanning.Domain.EventId

  @enforce_keys [:event_id, :mode]
  defstruct @enforce_keys

  @type t :: %__MODULE__{event_id: EventId.t(), mode: Event.mode()}
end
