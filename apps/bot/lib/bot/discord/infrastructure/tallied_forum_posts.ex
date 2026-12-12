defmodule Bot.Discord.Infrastructure.TalliedForumPosts do
  @moduledoc """
  The forum posts port (`Bot.Discord.Application.ForumPosts`) configured
  under `:event_post` in `config/config.exs`, each call counted in
  `Bot.Discord.Infrastructure.RedrawTally` as the one Discord request it
  makes, refused or not. `list_closed_posts/1` is the exception: it makes
  one request per page of 100 closed posts and is counted as one, since
  its answer does not say how many pages it read; neither use case a
  redraw runs calls it.
  """

  @behaviour Bot.Discord.Application.ForumPosts

  alias Bot.Discord.Infrastructure.RedrawTally

  @impl true
  def list_open_posts(guild_id, forum_id),
    do: RedrawTally.request(posts().list_open_posts(guild_id, forum_id))

  @impl true
  def fetch_post(post_id), do: RedrawTally.request(posts().fetch_post(post_id))

  @impl true
  def fetch_first_message(post_id),
    do: RedrawTally.request(posts().fetch_first_message(post_id))

  @impl true
  def list_closed_posts(forum_id), do: RedrawTally.request(posts().list_closed_posts(forum_id))

  @impl true
  def list_recent_closed_posts(forum_id),
    do: RedrawTally.request(posts().list_recent_closed_posts(forum_id))

  @impl true
  def create_post(forum_id, title, tag_ids, message),
    do: RedrawTally.request(posts().create_post(forum_id, title, tag_ids, message))

  @impl true
  def delete_post(post_id), do: RedrawTally.request(posts().delete_post(post_id))

  @impl true
  def reopen_post(post_id), do: RedrawTally.request(posts().reopen_post(post_id))

  @impl true
  def reopen_closed_post(post_id), do: RedrawTally.request(posts().reopen_closed_post(post_id))

  @impl true
  def close_and_lock_post(post_id), do: RedrawTally.request(posts().close_and_lock_post(post_id))

  @impl true
  def edit_post(post_id, title, tag_ids),
    do: RedrawTally.request(posts().edit_post(post_id, title, tag_ids))

  @impl true
  def edit_first_message(post_id, message),
    do: RedrawTally.request(posts().edit_first_message(post_id, message))

  @impl true
  def edit_first_message_text(post_id, text),
    do: RedrawTally.request(posts().edit_first_message_text(post_id, text))

  @impl true
  def set_post_flags(post_id, flags),
    do: RedrawTally.request(posts().set_post_flags(post_id, flags))

  @impl true
  def post_message(post_id, message),
    do: RedrawTally.request(posts().post_message(post_id, message))

  @impl true
  def member_of_post(post_id, user_id),
    do: RedrawTally.request(posts().member_of_post(post_id, user_id))

  @impl true
  def read_messages_after(post_id, after_id),
    do: RedrawTally.request(posts().read_messages_after(post_id, after_id))

  defp posts, do: Keyword.fetch!(Application.fetch_env!(:bot, :event_post), :forum_posts)
end
