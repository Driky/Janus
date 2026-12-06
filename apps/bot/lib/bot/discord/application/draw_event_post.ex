defmodule Bot.Discord.Application.DrawEventPost do
  @moduledoc """
  Draws the forum post of an event: makes sure it exists, then redraws it
  from the event as the server says it now. Every handler for an event
  runs it, so the post converges on the event's current state whichever
  ran last.
  """

  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventForumPost
  alias Bot.Discord.Domain.Forum
  alias Bot.Discord.Domain.StatusCard

  @typedoc """
  The ports it runs with: the server, Discord's forums and their posts,
  and how long to wait, in milliseconds, before the one retry of a run a
  passing failure stopped.
  """
  @type ports :: %{
          server: module(),
          forums: module(),
          posts: module(),
          retry_delay: non_neg_integer()
        }

  @typedoc """
  How a run ended: the post drawn, or nothing to draw, since a reader
  acting for no Person does not see the event (a draft, or gone).
  """
  @type outcome :: :drawn | :not_published

  @doc "Draws the post of the event `event_id` with `ports`."
  @spec run(ports(), String.t()) :: {:ok, outcome()} | {:error, term()}
  def run(%{server: server} = ports, event_id) do
    case server.get_event(event_id, nil) do
      {:ok, %Event{} = event} -> ensure_post(ports, event)
      {:error, :not_found} -> {:ok, :not_published}
    end
  end

  # No post recorded: the post is created in the forum fixed at publish,
  # then recorded.
  defp ensure_post(ports, %Event{forum_post: %EventForumPost{post_id: nil} = forum_post} = event) do
    {:ok, _bot_user_id} = ports.forums.bot_user_id()
    {:ok, forum} = ports.forums.fetch_forum(forum_post.forum_channel_id)

    {:ok, _open_posts} =
      ports.posts.list_open_posts(event.discord_server_id, forum_post.forum_channel_id)

    {:ok, _closed_posts} = ports.posts.list_recent_closed_posts(forum_post.forum_channel_id)
    {:ok, tag_id} = tag_id(forum, event)

    {:ok, post_id} =
      ports.posts.create_post(
        forum.id,
        StatusCard.post_title(event),
        [tag_id],
        %{embed: StatusCard.card(event)}
      )

    {:ok, _recorded} = ports.server.record_forum_post(event.event_id, post_id)
    {:ok, :drawn}
  end

  # The forum's tag of the event's status, found by its name.
  defp tag_id(%Forum{available_tags: tags}, %Event{} = event) do
    {:ok, name} = StatusCard.tag(event)
    %{id: tag_id} = Enum.find(tags, &(&1.name == name))
    {:ok, tag_id}
  end
end
