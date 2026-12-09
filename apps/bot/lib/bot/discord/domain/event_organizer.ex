defmodule Bot.Discord.Domain.EventOrganizer do
  @moduledoc """
  A Person who organizes an event, as the server names them: their
  PersonId, the name they go by, and their Discord user ID, nil for a
  Person with no Discord account (a web-only Person).
  """

  @enforce_keys [:person_id, :display_name, :discord_user_id]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          person_id: String.t(),
          display_name: String.t(),
          discord_user_id: String.t() | nil
        }
end
