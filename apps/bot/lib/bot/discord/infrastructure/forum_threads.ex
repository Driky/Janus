defmodule Bot.Discord.Infrastructure.ForumThreads do
  @moduledoc """
  The forum posts port (`Bot.Discord.Application.ForumPosts`) over
  Discord's REST API, through `Bot.Discord.Infrastructure.DiscordApi`. A
  forum post is a thread in the forum; this translates Discord's threads
  into `Bot.Discord.Domain.ForumPost`s, so no Discord type crosses inward.
  """

  alias Bot.Discord.Domain.ForumPost

  def list_open_posts(guild_id, forum_id) do
    {:ok, %{"threads" => threads}} =
      discord_api().list_active_guild_threads(String.to_integer(guild_id))

    {:ok, for(%{"parent_id" => ^forum_id} = thread <- threads, do: to_post(thread))}
  end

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
