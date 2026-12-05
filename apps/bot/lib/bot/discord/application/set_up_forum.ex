defmodule Bot.Discord.Application.SetUpForum do
  @moduledoc """
  The use case behind `/setup`: a server admin picks a forum, the bot locks
  it so only the bot creates posts and sets tags, then asks the server to
  save it as the Discord server's forum channel.
  """

  alias Bot.Discord.Domain.ForumLock
  alias Bot.Discord.Domain.ForumSetup

  # Discord's channel type for a forum.
  @forum 15

  @typedoc """
  The channel an admin picked, as the interaction resolved it: its ID and
  its guild's, as decimal strings, and its Discord channel type.
  """
  @type request :: %{guild_id: String.t(), channel_id: String.t(), channel_type: integer()}

  @doc """
  Sets up the picked forum through `forums`, an implementation of
  `Bot.Discord.Application.Forums`, and `server`, one of
  `Bot.Discord.Application.Server`, and returns how it went.
  """
  @spec run(module(), module(), request()) :: ForumSetup.outcome()
  def run(_forums, _server, %{channel_id: channel_id, channel_type: channel_type})
      when channel_type != @forum,
      do: {:not_a_forum, channel_id}

  def run(forums, server, %{guild_id: guild_id, channel_id: forum_id}) do
    {:ok, forum} = forums.fetch_forum(forum_id)
    {:ok, bot_user_id} = forums.bot_user_id()

    # Checked before any write, so a forum the bot cannot fully lock is
    # left as it was.
    case ForumLock.tags(forum) do
      {:ok, tags} -> lock_and_save(forums, server, guild_id, forum, bot_user_id, tags)
      {:error, {:too_many_tags, tag_count}} -> {:too_many_tags, forum_id, tag_count}
    end
  end

  defp lock_and_save(forums, server, guild_id, forum, bot_user_id, tags) do
    forum_id = forum.id
    :ok = forums.put_overwrite(forum_id, ForumLock.everyone_overwrite(forum))
    :ok = forums.put_overwrite(forum_id, ForumLock.bot_overwrite(forum, bot_user_id))
    :ok = forums.set_tags(forum_id, tags)
    :ok = forums.set_flags(forum_id, ForumLock.flags(forum))
    :ok = server.set_forum_channel(guild_id, forum_id)
    {:locked, forum_id}
  end
end
