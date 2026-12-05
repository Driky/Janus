defmodule Bot.Discord.Domain.Forum do
  @moduledoc """
  A Discord forum channel as the setup command reads it, as plain data: its
  ID and its guild's, as decimal strings, its permission overwrites, its
  tags and its channel flags.
  """

  alias Bot.Discord.Domain.PermissionOverwrite

  @enforce_keys [:id, :guild_id, :permission_overwrites, :available_tags, :flags]
  defstruct [:id, :guild_id, :permission_overwrites, :available_tags, :flags]

  @type t :: %__MODULE__{
          id: String.t(),
          guild_id: String.t(),
          permission_overwrites: [PermissionOverwrite.t()],
          available_tags: [Bot.Discord.Domain.ForumTag.t()],
          flags: non_neg_integer()
        }
end
