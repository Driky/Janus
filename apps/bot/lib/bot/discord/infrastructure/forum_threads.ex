defmodule Bot.Discord.Infrastructure.ForumThreads do
  @moduledoc """
  The forum posts port (`Bot.Discord.Application.ForumPosts`) over
  Discord's REST API, through `Bot.Discord.Infrastructure.DiscordApi`. A
  forum post is a thread in the forum; this translates Discord's threads
  into `Bot.Discord.Domain.ForumPost`s, so no Discord type crosses inward.
  """

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.ForumPost

  def list_open_posts(guild_id, forum_id) do
    {:ok, %{"threads" => threads}} =
      discord_api().list_active_guild_threads(String.to_integer(guild_id))

    {:ok, for(%{"parent_id" => ^forum_id} = thread <- threads, do: to_post(thread))}
  end

  def list_closed_posts(forum_id), do: list_closed_posts(String.to_integer(forum_id), nil, [])

  # Discord answers a page of at most 100, newest archived first, and says
  # whether older ones remain: the next page asks for those archived before
  # the last post of this one. An empty page ends the listing, whatever it
  # says, since it gives no timestamp to go on from.
  defp list_closed_posts(forum_id, before, pages) do
    {:ok, %{"threads" => threads, "has_more" => has_more}} =
      discord_api().list_public_archived_threads(forum_id, before)

    pages = [threads | pages]

    if has_more and threads != [] do
      last_timestamp = List.last(threads)["thread_metadata"]["archive_timestamp"]
      list_closed_posts(forum_id, last_timestamp, pages)
    else
      {:ok, pages |> Enum.reverse() |> Enum.concat() |> Enum.map(&to_post/1)}
    end
  end

  def create_post(forum_id, title, tag_ids, message) do
    thread = %{name: title, applied_tags: tag_ids, message: discord_message(message)}

    {:ok, %{"id" => post_id}} =
      discord_api().create_forum_thread(String.to_integer(forum_id), thread)

    {:ok, post_id}
  end

  def delete_post(post_id) do
    {:ok, _post} = discord_api().delete_channel(String.to_integer(post_id))
    :ok
  end

  # A post's first message has the post's ID.
  def edit_first_message(post_id, message) do
    id = String.to_integer(post_id)
    {:ok, _message} = discord_api().edit_message(id, id, discord_message(message))
    :ok
  end

  def edit_post(post_id, title, tag_ids),
    do: modify(post_id, %{name: title, applied_tags: tag_ids})

  # Archiving a post unpins it; a locked one only moderators can reopen,
  # which the bot is through Manage Threads.
  def reopen_post(post_id), do: modify(post_id, %{archived: false, locked: false})

  def set_post_flags(post_id, flags), do: modify(post_id, %{flags: flags})

  defp modify(post_id, changes) do
    {:ok, _post} = discord_api().modify_channel(String.to_integer(post_id), changes)
    :ok
  end

  # The buttons sit in one action row (component type 1), each a primary
  # (style 1) button (component type 2).
  defp discord_message(%{content: content, buttons: buttons}) do
    row = %{type: 1, components: Enum.map(buttons, &discord_button/1)}
    %{content: content, components: [row]}
  end

  defp discord_button(%{label: label, button_id: button_id}),
    do: %{type: 2, style: 1, label: label, custom_id: ButtonId.encode(button_id)}

  # Discord's channel object marks a thread's flags and tags optional: one
  # it leaves out has none.
  defp to_post(thread) do
    metadata = thread["thread_metadata"]

    %ForumPost{
      id: thread["id"],
      owner_id: thread["owner_id"],
      name: thread["name"],
      applied_tag_ids: Map.get(thread, "applied_tags", []),
      flags: Map.get(thread, "flags", 0),
      archived?: metadata["archived"],
      locked?: metadata["locked"]
    }
  end

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end
