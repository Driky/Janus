defmodule Bot.Discord.Domain.PersonalEventView do
  @moduledoc """
  The personal event view of one Person for one event, as the server
  gives it: the event, the Person's own participation status as the
  server names it (so far `interested`, `going` or `declined`), nil while they have none, and
  the event's roster, in the order its participants joined the event.
  """

  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.RosterParticipant

  @enforce_keys [:event, :participation_status, :roster]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          event: Event.t(),
          participation_status: String.t() | nil,
          roster: [RosterParticipant.t()]
        }
end
