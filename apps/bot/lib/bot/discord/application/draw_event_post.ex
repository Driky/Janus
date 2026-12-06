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
  alias Bot.Discord.Domain.ForumPost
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
  How a run ended: the post drawn; nothing to draw, since a reader acting
  for no Person does not see the event (a draft, or gone); or the post
  recorded is gone from Discord (a moderator deleted it, or its first
  message), which the caller logs, since no other post can be recorded.
  """
  @type outcome :: :drawn | :not_published | {:post_gone, post_id :: String.t()}

  @typedoc """
  Why a run failed: the forum lacks the tag of the event's status, which
  an admin renamed or deleted, and running `/setup` again puts back
  (`{:tag_missing, name}`).
  """
  @type failure :: {:tag_missing, tag_name :: String.t()}

  @doc "Draws the post of the event `event_id` with `ports`."
  @spec run(ports(), String.t()) :: {:ok, outcome()} | {:error, failure()}
  def run(ports, event_id) do
    case attempt(ports, event_id) do
      {:error, {_step, reason} = failure} ->
        if passing?(reason) do
          Process.sleep(ports.retry_delay)
          attempt(ports, event_id)
        else
          {:error, failure}
        end

      outcome ->
        outcome
    end
  end

  # A failure a moment later may not meet: the server away, timing out,
  # failing or limiting the bot's rate.
  defp passing?(:unavailable), do: true
  defp passing?(_reason), do: false

  defp attempt(%{server: server} = ports, event_id) do
    case server.get_event(event_id, nil) do
      {:ok, %Event{} = event} -> ensure_post(ports, event)
      {:error, :not_found} -> {:ok, :not_published}
      {:error, reason} -> {:error, {:read_event, reason}}
    end
  end

  # No post recorded: Discord is looked in first, for a post of the bot's
  # that carries the event's post marker, which a run that crashed before
  # recording it left; else the post is created in the forum fixed at
  # publish. Either is then recorded.
  defp ensure_post(ports, %Event{forum_post: %EventForumPost{post_id: nil}} = event) do
    {:ok, bot_user_id} = ports.forums.bot_user_id()

    case find_post(ports, event, bot_user_id) do
      {:ok, post_id} -> record(ports, event, post_id, :found)
      :none -> create_post(ports, event)
    end
  end

  # A post recorded: redrawn in place.
  defp ensure_post(ports, %Event{forum_post: %EventForumPost{post_id: post_id}} = event) do
    case ports.posts.fetch_post(post_id) do
      {:ok, post} -> redraw(ports, event, post)
      # A moderator deleted it. The reference is first writer wins, so no
      # other post could be recorded: none is created.
      {:error, :unknown_channel} -> {:ok, {:post_gone, post_id}}
    end
  end

  defp redraw(ports, event, %ForumPost{id: post_id} = post) do
    {:ok, forum} = ports.forums.fetch_forum(event.forum_post.forum_channel_id)

    with {:ok, tag_ids} <- tag_ids(forum, event, post) do
      case ports.posts.edit_first_message(post_id, %{embed: StatusCard.card(event)}) do
        :ok -> retitle(ports, event, post, tag_ids)
        # A moderator deleted the status card, which can never be edited
        # again: the post is left as it is.
        {:error, :unknown_message} -> {:ok, {:post_gone, post_id}}
      end
    end
  end

  # Discord allows two renames of a channel in 10 minutes, and Nostrum
  # would wait out the limit, so a post already right is left alone.
  defp retitle(ports, event, %ForumPost{id: post_id} = post, tag_ids) do
    title = StatusCard.post_title(event)

    if post.name != title or Enum.sort(post.applied_tag_ids) != Enum.sort(tag_ids) do
      :ok = ports.posts.edit_post(post_id, title, tag_ids)
    end

    {:ok, :drawn}
  end

  # The tags the post carries: its status's tag, or, for a status with no
  # tag (Took place), the ones it has.
  defp tag_ids(forum, event, post) do
    case StatusCard.tag(event) do
      {:ok, _name} ->
        with {:ok, tag_id} <- tag_id(forum, event), do: {:ok, [tag_id]}

      :none ->
        {:ok, post.applied_tag_ids}
    end
  end

  # The bot's posts titled as the event, open or recently closed (one page
  # of the closed ones, newest first: a post closed long ago is not looked
  # for), whose first message carries the event's post marker.
  defp find_post(ports, %Event{forum_post: forum_post} = event, bot_user_id) do
    forum_id = forum_post.forum_channel_id
    {:ok, open_posts} = ports.posts.list_open_posts(event.discord_server_id, forum_id)
    {:ok, closed_posts} = ports.posts.list_recent_closed_posts(forum_id)
    title = StatusCard.post_title(event)
    marker = StatusCard.post_marker(event.event_id)

    (open_posts ++ closed_posts)
    |> Enum.filter(&(&1.owner_id == bot_user_id and &1.name == title))
    |> Enum.find_value(:none, fn post ->
      {:ok, first_message} = ports.posts.fetch_first_message(post.id)
      if first_message.footer == marker, do: {:ok, post.id}
    end)
  end

  defp create_post(ports, %Event{forum_post: forum_post} = event) do
    {:ok, forum} = ports.forums.fetch_forum(forum_post.forum_channel_id)

    with {:ok, tag_id} <- tag_id(forum, event) do
      create_tagged_post(ports, event, forum, tag_id)
    end
  end

  defp create_tagged_post(ports, event, forum, tag_id) do
    {:ok, post_id} =
      ports.posts.create_post(
        forum.id,
        StatusCard.post_title(event),
        [tag_id],
        %{embed: StatusCard.card(event)}
      )

    record(ports, event, post_id, :created)
  end

  # The server keeps the first post recorded. When another won, as when two
  # bots of an overlapping deploy each created one, the event read again
  # names the winner: the post this run created is deleted, never one it
  # found, and the winner is redrawn, so the forum ends with one post.
  defp record(ports, %Event{event_id: event_id}, post_id, how) do
    case ports.server.record_forum_post(event_id, post_id) do
      {:ok, _recorded} -> {:ok, :drawn}
      {:error, :conflict} -> another_post_won(ports, event_id, post_id, how)
    end
  end

  defp another_post_won(ports, event_id, post_id, how) do
    {:ok, %Event{forum_post: %EventForumPost{post_id: winner_id}} = current} =
      ports.server.get_event(event_id, nil)

    if how == :created and winner_id != post_id, do: :ok = ports.posts.delete_post(post_id)
    ensure_post(ports, current)
  end

  # The forum's tag of the event's status, found by the name the lock
  # gives it. An admin may have renamed or deleted it since /setup, which
  # puts it back.
  defp tag_id(%Forum{available_tags: tags}, %Event{} = event) do
    {:ok, name} = StatusCard.tag(event)

    case Enum.find(tags, &(&1.name == name)) do
      %{id: tag_id} -> {:ok, tag_id}
      nil -> {:error, {:tag_missing, name}}
    end
  end
end
