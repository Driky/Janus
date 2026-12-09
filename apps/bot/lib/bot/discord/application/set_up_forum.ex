defmodule Bot.Discord.Application.SetUpForum do
  @moduledoc """
  The use case behind `/setup`: a Discord server admin picks a forum, the
  bot locks it so only the bot creates posts and sets tags
  (`Bot.Discord.Domain.ForumLock`), then asks the server to save it as the
  Discord server's forum channel.

  Only a Discord server admin may: Discord shows the command by default
  to members with Administrator, a default a Discord server admin can
  widen, so a member without admin rights (the `discord_server_admin?` of
  their `Bot.Discord.Domain.DiscordMember`, false too when the bot could
  not read them) gets a reply saying so, and nothing is touched. The
  server checks again, with the role check of its Identity context,
  before it saves.

  The lock goes in steps, each a call to Discord: the bot's own
  overwrite, then the `@everyone` overwrite, so a failure in between
  never leaves the bot unable to post, then the tags and the Require tag
  flag as `Bot.Discord.Domain.ForumLock.tag_lock/1` lays them out. Discord
  refuses to turn on Require tag while every tag is moderated, so on a
  forum that requires no tag yet the tags go first with Start here open
  to members, then the flag, then, read back with the IDs Discord gave
  them, every tag moderated. In between, the `@everyone` deny keeps most
  members from posting, but a member whose role overwrite allows Send
  Messages can post tagged Start here, and that window stays open should
  the final write be refused, until `/setup` runs again. On a forum that
  already requires a tag, one write moderates every tag. The server saves the forum only
  once every step succeeded, so the bot never posts in a forum members
  can post in too. A refused step stops the setup there, and may leave
  the forum partly locked; running `/setup` again redoes every step and
  leaves what is in place as it is.

  Once the server saved the forum, and only then, it posts and pins the
  Start here post there (`Bot.Discord.Application.PostStartHere`): the
  outcome then names the post, or, should Discord refuse a step of it,
  says the forum is saved but the post failed, and where. Running `/setup`
  again finishes it.

  Two things it does not do. Picking a different forum leaves the one
  picked before locked, with its Start here post: nothing unlocks or
  cleans it, so a Discord server admin does that by hand, and that post's buttons keep
  working, since they carry no event ID. And two setups of one server at
  once, on different forums, lock both, while the server keeps the one
  saved last.
  """

  alias Bot.Discord.Application.PostStartHere
  alias Bot.Discord.Domain.DiscordMember
  alias Bot.Discord.Domain.ForumLock
  alias Bot.Discord.Domain.ForumSetup

  # Discord's channel type for a forum.
  @forum 15

  @typedoc """
  The member who ran `/setup`, and the channel they picked, as the
  interaction resolved it: its ID, as a decimal string, and its Discord
  channel type. The forum is saved for the Discord server the member acts
  in.
  """
  @type request :: %{
          member: DiscordMember.t(),
          channel_id: String.t(),
          channel_type: integer()
        }

  @doc """
  Sets up the picked forum through `forums`, an implementation of
  `Bot.Discord.Application.Forums`, `posts`, one of
  `Bot.Discord.Application.ForumPosts`, and `server`, one of
  `Bot.Discord.Application.Server`, and returns how it went.
  """
  @spec run(module(), module(), module(), request()) :: ForumSetup.outcome()
  def run(_forums, _posts, _server, %{
        member: %DiscordMember{discord_server_admin?: false},
        channel_id: channel_id
      }),
      do: {:not_discord_server_admin, channel_id}

  def run(_forums, _posts, _server, %{channel_id: channel_id, channel_type: channel_type})
      when channel_type != @forum,
      do: {:not_a_forum, channel_id}

  def run(forums, posts, server, %{member: member, channel_id: forum_id}) do
    with {:ok, forum} <- step(:read, forums.fetch_forum(forum_id)),
         {:ok, bot_user_id} <- forums.bot_user_id(),
         # Checked before any write, so a forum the bot cannot fully lock
         # is left as it was.
         {:ok, tag_lock} <- ForumLock.tag_lock(forum),
         :ok <-
           step(
             :permissions,
             forums.put_overwrite(forum_id, ForumLock.bot_overwrite(forum, bot_user_id))
           ),
         :ok <-
           step(:permissions, forums.put_overwrite(forum_id, ForumLock.everyone_overwrite(forum))),
         :ok <- lock_tags(forums, forum_id, tag_lock) do
      with :ok <- save(server, member, forum_id) do
        post_start_here(forums, posts, forum_id, bot_user_id)
      end
    else
      {:error, :bot_user_unknown} ->
        {:still_connecting, forum_id}

      {:error, {:too_many_tags, tag_count}} ->
        {:too_many_tags, forum_id, tag_count}

      {:partly_locked, {:too_many_tags, tag_count}} ->
        {:too_many_tags_partly_locked, forum_id, tag_count}

      {:refused, step, refusal} ->
        {:discord_refused, forum_id, step, refusal}
    end
  end

  # The tags Discord created in the first write have IDs only Discord
  # knows, so the forum is read again before every tag turns moderated:
  # tags sent without their IDs would be created anew. Should someone have
  # added tags in between so the bot's no longer fit, the overwrites, the
  # opening tags and the flag are already written: the forum is partly
  # locked, unlike when the first read finds too many tags.
  defp lock_tags(forums, forum_id, {:require_tag, opening_tags, flags}) do
    with :ok <- step(:tags, forums.set_tags(forum_id, opening_tags)),
         :ok <- step(:flags, forums.set_flags(forum_id, flags)),
         {:ok, tagged_forum} <- step(:read, forums.fetch_forum(forum_id)),
         {:ok, tags} <- partly_locked(ForumLock.tags(tagged_forum)) do
      step(:tags, forums.set_tags(forum_id, tags))
    end
  end

  defp lock_tags(forums, forum_id, {:moderate_tags, tags}),
    do: step(:tags, forums.set_tags(forum_id, tags))

  defp partly_locked({:ok, tags}), do: {:ok, tags}
  defp partly_locked({:error, too_many_tags}), do: {:partly_locked, too_many_tags}

  # The server port has already logged why it failed, and gives the coarse
  # reason the reply needs.
  defp save(server, member, forum_id) do
    case server.set_forum_channel(member, forum_id) do
      :ok -> :ok
      {:error, reason} -> {:server_failed, forum_id, reason}
    end
  end

  # Only once the server saved the forum: a forum it did not save is not
  # the server's forum.
  defp post_start_here(forums, posts, forum_id, bot_user_id) do
    case PostStartHere.run(forums, posts, forum_id, bot_user_id) do
      {:ok, post_id} -> {:locked, forum_id, post_id}
      {:refused, step, refusal} -> {:start_here_failed, forum_id, step, refusal}
      :start_here_tag_missing -> {:start_here_tag_missing, forum_id}
    end
  end

  defp step(_step, :ok), do: :ok
  defp step(_step, {:ok, value}), do: {:ok, value}
  defp step(step, {:error, refusal}), do: {:refused, step, refusal}
end
