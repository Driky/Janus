defmodule Bot.Discord.Application.PostStartHere do
  @moduledoc """
  Posts and pins the Start here post in the server's forum, once `/setup`
  has locked it and the server saved it.
  """

  alias Bot.Discord.Domain.ForumPost
  alias Bot.Discord.Domain.ForumSetup
  alias Bot.Discord.Domain.StartHere

  @doc """
  Puts the Start here post in place in the forum `forum_id`, through
  `forums`, an implementation of `Bot.Discord.Application.Forums`, and
  `posts`, one of `Bot.Discord.Application.ForumPosts`, and returns its ID,
  or the step Discord refused and why.
  """
  @spec run(module(), module(), String.t(), String.t()) ::
          {:ok, String.t()}
          | {:refused, ForumSetup.start_here_step(), ForumSetup.refusal()}
  def run(forums, posts, forum_id, bot_user_id) do
    with {:ok, forum} <- step(:read, forums.fetch_forum(forum_id)),
         {:ok, tag_id} <- StartHere.tag_id(forum),
         {:ok, open_posts} <-
           step(:list_open_posts, posts.list_open_posts(forum.guild_id, forum_id)),
         {:ok, closed_posts} <- step(:list_closed_posts, posts.list_closed_posts(forum_id)) do
      reconciliation = StartHere.reconcile(open_posts ++ closed_posts, bot_user_id, tag_id)

      with :ok <- each(reconciliation.delete, :delete, &posts.delete_post(&1.id)),
           {:ok, post} <- put_in_place(posts, forum_id, bot_user_id, tag_id, reconciliation.keep),
           :ok <- each(reconciliation.unpin, :unpin, &unpin(posts, &1)),
           :ok <- step(:pin, pin(posts, post)) do
        {:ok, post.id}
      end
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

  defp put_in_place(posts, _forum_id, _bot_user_id, _tag_id, %ForumPost{} = post) do
    with :ok <- step(:reopen, reopen(posts, post)),
         :ok <- step(:edit_post, retitle(posts, post)),
         :ok <- step(:edit_message, posts.edit_first_message(post.id, StartHere.message())) do
      {:ok, post}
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
