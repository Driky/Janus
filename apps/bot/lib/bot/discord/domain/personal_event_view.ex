defmodule Bot.Discord.Domain.PersonalEventView do
  @moduledoc """
  The personal event view of one Person for one event, as the server
  gives it: the Person it is for, by their PersonId, the event, the
  Person's own participation status as the server names it (so far
  `interested`, `going`, `declined` or `withdrawn`), nil while they have
  none, and the event's roster, in the order its participants joined it,
  a participant who declined or withdrew and came back counting from
  their return.
  """

  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.RosterParticipant

  @enforce_keys [:person_id, :event, :participation_status, :roster]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          person_id: String.t(),
          event: Event.t(),
          participation_status: String.t() | nil,
          roster: [RosterParticipant.t()]
        }
end
