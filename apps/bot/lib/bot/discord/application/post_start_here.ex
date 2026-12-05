defmodule Bot.Discord.Application.PostStartHere do
  @moduledoc """
  Posts and pins the Start here post in the server's forum, once `/setup`
  has locked it and the server saved it.
  """

  alias Bot.Discord.Domain.ForumPost
  alias Bot.Discord.Domain.StartHere

  @doc """
  Puts the Start here post in place in the forum `forum_id`, through
  `forums`, an implementation of `Bot.Discord.Application.Forums`, and
  `posts`, one of `Bot.Discord.Application.ForumPosts`, and returns its ID.
  """
  @spec run(module(), module(), String.t(), String.t()) :: {:ok, String.t()}
  def run(forums, posts, forum_id, bot_user_id) do
    {:ok, forum} = forums.fetch_forum(forum_id)
    {:ok, tag_id} = StartHere.tag_id(forum)
    {:ok, open_posts} = posts.list_open_posts(forum.guild_id, forum_id)
    {:ok, closed_posts} = posts.list_closed_posts(forum_id)

    reconciliation = StartHere.reconcile(open_posts ++ closed_posts, bot_user_id, tag_id)
    Enum.each(reconciliation.delete, fn extra -> :ok = posts.delete_post(extra.id) end)

    post = put_in_place(posts, forum_id, bot_user_id, tag_id, reconciliation.keep)

    Enum.each(reconciliation.unpin, fn pinned ->
      :ok = posts.set_post_flags(pinned.id, ForumPost.unpinned(pinned.flags))
    end)

    :ok = pin(posts, post)
    {:ok, post.id}
  end

  # Creates the post when the forum holds none of the bot's, or brings the
  # one kept up to date.
  defp put_in_place(posts, forum_id, bot_user_id, tag_id, nil = _keep) do
    title = StartHere.title()
    {:ok, post_id} = posts.create_post(forum_id, title, [tag_id], StartHere.message())

    %ForumPost{
      id: post_id,
      owner_id: bot_user_id,
      name: title,
      applied_tag_ids: [tag_id],
      flags: 0,
      archived?: false,
      locked?: false
    }
  end

  defp put_in_place(posts, _forum_id, _bot_user_id, _tag_id, %ForumPost{} = post) do
    :ok = reopen(posts, post)
    :ok = retitle(posts, post)
    :ok = posts.edit_first_message(post.id, StartHere.message())
    post
  end

  # Discord refuses to edit a closed post.
  defp reopen(posts, %ForumPost{} = post) do
    if post.archived? or post.locked?,
      do: posts.reopen_post(post.id),
      else: :ok
  end

  defp pin(posts, %ForumPost{} = post) do
    if ForumPost.pinned?(post),
      do: :ok,
      else: posts.set_post_flags(post.id, ForumPost.pinned(post.flags))
  end

  # Discord lets a channel be renamed twice in 10 minutes and Nostrum waits
  # out the limit, so a post that has its title is not renamed again.
  defp retitle(posts, %ForumPost{} = post) do
    title = StartHere.title()

    if post.name == title,
      do: :ok,
      else: posts.edit_post(post.id, title, post.applied_tag_ids)
  end
end
