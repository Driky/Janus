defmodule Bot.Discord.Domain.DiscordMember do
  @moduledoc """
  The Discord member behind an interaction, as plain data: their user ID, a
  snowflake held as its decimal string, the name they go by on Discord, the
  Discord server they act in, as its ID's decimal string, and whether they
  hold admin rights there (the Administrator permission, the server's owner
  included). Acting outside any server, as in a direct message, they have
  no server and no admin rights, the defaults.

  The infrastructure layer builds it from Nostrum's structs, so no Discord
  type crosses inward: admin rights arrive as a boolean, never as
  Discord's permission bits.
  """

  @enforce_keys [:user_id, :display_name]
  defstruct [:user_id, :display_name, server_id: nil, discord_server_admin?: false]

  @type t :: %__MODULE__{
          user_id: String.t(),
          display_name: String.t(),
          server_id: String.t() | nil,
          discord_server_admin?: boolean()
        }
end
