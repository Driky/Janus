defmodule Bot.Discord.Domain.ForumPost do
  @moduledoc """
  A post of a Discord forum (a thread in it), as plain data: its ID and
  the ID of the user who created it, as decimal strings, its title, the IDs
  of the tags it carries, its channel flags, and whether it is closed
  (archived) or locked.
  """

  import Bitwise

  @enforce_keys [:id, :owner_id, :name, :applied_tag_ids, :flags, :archived?, :locked?]
  defstruct [:id, :owner_id, :name, :applied_tag_ids, :flags, :archived?, :locked?]

  @type t :: %__MODULE__{
          id: String.t(),
          owner_id: String.t(),
          name: String.t(),
          applied_tag_ids: [String.t()],
          flags: non_neg_integer(),
          archived?: boolean(),
          locked?: boolean()
        }

  # PINNED, a channel flag of forum posts. A forum pins at most one post.
  @pinned 1 <<< 1

  @doc "Whether the post is the forum's pinned post."
  @spec pinned?(t()) :: boolean()
  def pinned?(%__MODULE__{flags: flags}), do: (flags &&& @pinned) == @pinned

  @doc "The channel flags `flags`, with the post pinned."
  @spec pinned(non_neg_integer()) :: non_neg_integer()
  def pinned(flags), do: flags ||| @pinned

  @doc "The channel flags `flags`, with the post no longer pinned."
  @spec unpinned(non_neg_integer()) :: non_neg_integer()
  # Clearing the bit with bxor, rather than with a mask from bnot, which
  # is negative, keeps the result visibly non-negative to Dialyzer.
  def unpinned(flags), do: bxor(flags, flags &&& @pinned)
end
