defmodule Server.EventPlanning.Domain.PlaceSet do
  @moduledoc """
  The domain event the setting of an event's place records: the fact that
  its organizers set it, changed it or cleared it. It names the event and
  the organizer who set it by their IDs, and carries the place, nil when
  it was cleared; a consumer reads what else it needs.
  """

  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.PersonId
  alias Server.EventPlanning.Domain.Place

  @enforce_keys [:event_id, :person_id, :place]
  defstruct [:event_id, :person_id, :place]

  @type t :: %__MODULE__{event_id: EventId.t(), person_id: PersonId.t(), place: Place.t() | nil}
end
