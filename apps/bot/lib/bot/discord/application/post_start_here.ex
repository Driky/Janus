defmodule Bot.Discord.Application.PostStartHere do
  @moduledoc """
  Posts and pins the Start here post in the server's forum, once `/setup`
  has locked it and the server saved it, so members can start an event or
  open their to-do list without a command.

  The bot holds no state and the server never hears of the post, so the
  bot finds it again in Discord each time: a post the bot owns that
  carries the Start here tag, open or closed
  (`Bot.Discord.Domain.StartHere.reconcile/3`). It reads the forum again
  for the Start here tag's ID, which the lock may just have created, lists
  the forum's open posts, then its closed ones, then:

  1. deletes every other post of the bot's tagged Start here, so a rerun
     leaves one: two setups of one forum at the same moment can each
     create a post, since each lists the forum before the other creates,
     and the next `/setup` deletes the extra one;
  2. creates the post with the Start here tag, which the locked forum
     requires, or reopens the one kept if it is closed or locked, retitles
     it if its title changed, and edits its first message to the current
     text and buttons; should a moderator have deleted that message, which
     then can never be edited, it deletes the post and creates a new one;
  3. unpins any other pinned post, its other flags kept, since a forum pins
     one post and Discord refuses a second, then pins the post unless it
     already is.

  A post the bot does not own is never deleted, only unpinned. A refused
  step stops there and says which and why; running `/setup` again redoes
  every step and finishes it. Picking another forum leaves the Start here
  post of the forum picked before where it is: its buttons carry no event
  ID, so they keep working.
  """

  alias Bot.Discord.Domain.ForumPost
  alias Bot.Discord.Domain.ForumSetup
  alias Bot.Discord.Domain.StartHere

  @doc """
  Puts the Start here post in place in the forum `forum_id`, through
  `forums`, an implementation of `Bot.Discord.Application.Forums`, and
  `posts`, one of `Bot.Discord.Application.ForumPosts`, and returns its ID,
  or the step Discord refused and why, or `:start_here_tag_missing` when
  the forum read again lacks its Start here tag, which a Discord server
  admin renamed or deleted after the lock.
  """
  @spec run(module(), module(), String.t(), String.t()) ::
          {:ok, String.t()}
          | {:refused, ForumSetup.start_here_step(), ForumSetup.refusal()}
          | :start_here_tag_missing
  def run(forums, posts, forum_id, bot_user_id) do
    with {:ok, forum} <- step(:read, forums.fetch_forum(forum_id)),
         {:ok, tag_id} <- start_here_tag_id(forum),
         {:ok, open_posts} <-
           step(:list_open_posts, posts.list_open_posts(forum.guild_id, forum_id)),
         {:ok, closed_posts} <- step(:list_closed_posts, posts.list_closed_posts(forum_id)) do
      # A post closed between the two listings is in both. The closed
      # listing, read last, says how it is now: closed, its pin cleared, so
      # it is reopened and pinned again rather than edited while closed.
      closed_ids = MapSet.new(closed_posts, & &1.id)
      found = Enum.reject(open_posts, &(&1.id in closed_ids)) ++ closed_posts
      reconciliation = StartHere.reconcile(found, bot_user_id, tag_id)

      # Discord clears the pin when a post is closed (archived), as measured,
      # so the flags read in the listing, before the kept post is reopened,
      # say rightly which posts to unpin and whether the kept one is pinned.
      with :ok <- each(reconciliation.delete, :delete, &posts.delete_post(&1.id)),
           {:ok, post} <- put_in_place(posts, forum_id, bot_user_id, tag_id, reconciliation.keep),
           :ok <- each(reconciliation.unpin, :unpin, &unpin(posts, &1)),
           :ok <- step(:pin, pin(posts, post)) do
        {:ok, post.id}
      end
    end
  end

  defp start_here_tag_id(forum) do
    case StartHere.tag_id(forum) do
      {:ok, tag_id} -> {:ok, tag_id}
      {:error, :no_start_here_tag} -> :start_here_tag_missing
    end
  end

  # Creates the post when the forum holds none of the bot's, or brings the
  # one kept up to date.
  defp put_in_place(posts, forum_id, bot_user_id, tag_id, nil = _keep) do
    title = StartHere.title()

    with {:ok, post_id} <-
           step(:create, posts.create_post(forum_id, title, [tag_id], StartHere.message())) do
      {:ok,
       %ForumPost{
         id: post_id,
         owner_id: bot_user_id,
         name: title,
         applied_tag_ids: [tag_id],
         flags: 0,
         archived?: false,
         locked?: false
       }}
    end
  end

  defp put_in_place(posts, forum_id, bot_user_id, tag_id, %ForumPost{} = post) do
    with :ok <- step(:reopen, reopen(posts, post)),
         :ok <- step(:edit_post, retitle(posts, post)) do
      case posts.edit_first_message(post.id, StartHere.message()) do
        :ok -> {:ok, post}
        {:error, :unknown_message} -> replace(posts, forum_id, bot_user_id, tag_id, post)
        {:error, refusal} -> {:refused, :edit_message, refusal}
      end
    end
  end

  # A moderator can delete the post's first message and keep the post, and
  # that message can never be edited again, so every rerun would fail on
  # it: the post is deleted and a new one created in its place.
  defp replace(posts, forum_id, bot_user_id, tag_id, %ForumPost{} = post) do
    with :ok <- step(:delete, posts.delete_post(post.id)) do
      put_in_place(posts, forum_id, bot_user_id, tag_id, nil)
    end
  end

  # Discord refuses to edit a closed post.
  defp reopen(posts, %ForumPost{} = post) do
    if post.archived? or post.locked?,
      do: posts.reopen_post(post.id),
      else: :ok
  end

  # Discord lets a channel be renamed twice in 10 minutes and Nostrum waits
  # out the limit, so a post that has its title is not renamed again.
  defp retitle(posts, %ForumPost{} = post) do
    title = StartHere.title()

    if post.name == title,
      do: :ok,
      else: posts.edit_post(post.id, title, post.applied_tag_ids)
  end

  defp unpin(posts, %ForumPost{} = post),
    do: posts.set_post_flags(post.id, ForumPost.unpinned(post.flags))

  defp pin(posts, %ForumPost{} = post) do
    if ForumPost.pinned?(post),
      do: :ok,
      else: posts.set_post_flags(post.id, ForumPost.pinned(post.flags))
  end

  # Runs `call` on each post in turn, stopping at the first refusal.
  defp each(posts, step, call) do
    Enum.reduce_while(posts, :ok, fn post, :ok ->
      case step(step, call.(post)) do
        :ok -> {:cont, :ok}
        refused -> {:halt, refused}
      end
    end)
  end

  defp step(_step, :ok), do: :ok
  defp step(_step, {:ok, value}), do: {:ok, value}
  defp step(step, {:error, refusal}), do: {:refused, step, refusal}
end
