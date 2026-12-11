defmodule Bot.Discord.Application.FollowEventPost do
  @moduledoc """
  Makes a Person who declared interest in an event follow its forum post,
  so the mentions and messages posted in it reach them: the status card's
  text is edited to mention them, then edited back (see
  `Bot.Discord.Domain.Following`).
  """

  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventForumPost
  alias Bot.Discord.Domain.Following

  @doc """
  Makes the Person `person_id` follow the post of the event `event_id`
  with `ports`, those of `Bot.Discord.Application.DrawEventPost`.
  """
  @spec run(map(), String.t(), String.t()) :: {:ok, :followed | :not_published | :cancelled}
  def run(%{server: server} = ports, event_id, person_id) do
    case server.get_event(event_id, nil) do
      {:ok, %Event{status: "cancelled"}} -> {:ok, :cancelled}
      {:ok, %Event{} = event} -> follow(ports, event, person_id)
      {:error, :not_found} -> {:ok, :not_published}
    end
  end

  defp follow(%{server: server, posts: posts}, event, person_id) do
    %Event{forum_post: %EventForumPost{post_id: post_id}} = event
    {:ok, discord_user_id} = server.get_person_discord_account(person_id)
    :ok = posts.edit_first_message_text(post_id, Following.mention(discord_user_id))
    :ok = posts.edit_first_message_text(post_id, Following.cleared())
    {:ok, :followed}
  end
end
