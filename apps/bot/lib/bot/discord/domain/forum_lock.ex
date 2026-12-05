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
  The `@everyone` overwrite that keeps members from creating posts: it
  denies Send Messages.
  """
  @spec everyone_overwrite(Forum.t()) :: PermissionOverwrite.t()
  def everyone_overwrite(%Forum{guild_id: guild_id}),
    do: %PermissionOverwrite{id: guild_id, type: :role, allow: 0, deny: @send_messages}
end
