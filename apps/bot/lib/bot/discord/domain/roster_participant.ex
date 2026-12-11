defmodule Bot.Discord.Domain.RosterParticipant do
  @moduledoc """
  A participant on an event's roster, as the server names them: their
  PersonId, the name they go by, their Discord user ID, nil for a Person
  with no Discord account (a web-only Person), and their participation
  status as the server names it (so far `interested` or `going`).
  """

  @enforce_keys [:person_id, :display_name, :discord_user_id, :status]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          person_id: String.t(),
          display_name: String.t(),
          discord_user_id: String.t() | nil,
          status: String.t()
        }
end
