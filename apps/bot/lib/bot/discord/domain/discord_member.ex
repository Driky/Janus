defmodule Bot.Discord.Domain.DiscordMember do
  @moduledoc """
  The Discord member behind an interaction, as plain data: their user ID, a
  snowflake held as its decimal string, and the name they go by on Discord.
  The infrastructure layer builds it from Nostrum's structs, so no Discord
  type crosses inward.
  """

  @enforce_keys [:user_id, :display_name]
  defstruct [:user_id, :display_name]

  @type t :: %__MODULE__{user_id: String.t(), display_name: String.t()}
end
