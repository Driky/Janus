defmodule Bot.Discord.Domain.ForumLock do
  @moduledoc """
  The lock that lets only the bot create posts and set tags in a forum,
  while members still reply, react, follow posts and add people to them:
  the settings the spike in `docs/spikes/forum-bot-only-posts.md` found.
  """

  import Bitwise

  alias Bot.Discord.Domain.Forum
  alias Bot.Discord.Domain.PermissionOverwrite

  # SEND_MESSAGES, which in a forum is the permission to create a post.
  @send_messages 1 <<< 11

  @doc "The Send Messages permission bit, which in a forum lets one create a post."
  @spec send_messages() :: pos_integer()
  def send_messages, do: @send_messages

  @doc """
  The `@everyone` overwrite that keeps members from creating posts: the
  forum's own, or an empty one, with Send Messages denied and not allowed.
  Every other bit stays as the server set it, so a server that hides the
  forum keeps hiding it. `@everyone` is the role whose ID is the guild's.
  """
  @spec everyone_overwrite(Forum.t()) :: PermissionOverwrite.t()
  def everyone_overwrite(%Forum{guild_id: guild_id} = forum) do
    forum
    |> overwrite(guild_id, :role)
    |> denying(@send_messages)
  end

  defp overwrite(%Forum{permission_overwrites: overwrites}, id, type) do
    Enum.find(overwrites, %PermissionOverwrite{id: id, type: type, allow: 0, deny: 0}, fn
      %PermissionOverwrite{id: ^id, type: ^type} -> true
      _other -> false
    end)
  end

  defp denying(%PermissionOverwrite{} = overwrite, bits),
    do: %{overwrite | allow: overwrite.allow &&& ~~~bits, deny: overwrite.deny ||| bits}
end
