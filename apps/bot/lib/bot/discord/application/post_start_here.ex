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

    %{keep: nil} = StartHere.reconcile(open_posts ++ closed_posts, bot_user_id, tag_id)

    message = StartHere.message()
    {:ok, post_id} = posts.create_post(forum_id, StartHere.title(), [tag_id], message)
    :ok = posts.set_post_flags(post_id, ForumPost.pinned(0))
    {:ok, post_id}
  end
end
