defmodule Bot.Discord.Domain.ForumTag do
  @moduledoc """
  A tag of a Discord forum, as plain data: its ID as a decimal string, or
  nil for one not created yet, its name, whether it is moderated (only
  members with Manage Threads, such as the bot, may add or remove it), and
  its emoji, a custom one by ID or a standard one by name, kept as the
  Discord server admin set it.
  """

  @enforce_keys [:id, :name, :moderated, :emoji_id, :emoji_name]
  defstruct [:id, :name, :moderated, :emoji_id, :emoji_name]

  @type t :: %__MODULE__{
          id: String.t() | nil,
          name: String.t(),
          moderated: boolean(),
          emoji_id: String.t() | nil,
          emoji_name: String.t() | nil
        }
end
