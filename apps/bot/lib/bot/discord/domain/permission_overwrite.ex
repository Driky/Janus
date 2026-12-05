defmodule Bot.Discord.Domain.PermissionOverwrite do
  @moduledoc """
  A permission overwrite on a Discord channel, as plain data: whose it is
  (a role, `@everyone` being the role whose ID is the guild's, or a
  member), by ID as a decimal string, and the permission bits it allows and
  denies. The infrastructure layer builds it from Discord's answer, so no
  Discord type crosses inward.
  """

  @enforce_keys [:id, :type, :allow, :deny]
  defstruct [:id, :type, :allow, :deny]

  @type t :: %__MODULE__{
          id: String.t(),
          type: :role | :member,
          allow: non_neg_integer(),
          deny: non_neg_integer()
        }
end
