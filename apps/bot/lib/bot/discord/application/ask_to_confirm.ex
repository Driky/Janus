defmodule Bot.Discord.Application.AskToConfirm do
  @moduledoc """
  Asks everyone Interested in an event whose date was set to confirm.
  """

  alias Bot.Discord.Application.DrawEventPost
  alias Bot.Discord.Application.Retry
  alias Bot.Discord.Domain.ConfirmRequest
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventSchedule

  # The most messages Discord gives in a page.
  @page 100

  # The most pages a lookup for the request reads: the 500 messages posted
  # first after the domain event.
  @max_pages 5

  def run(ports, request) do
    case draw(ports, request.event_id) do
      # Nothing to ask in: a post a moderator deleted, which no other post
      # can replace, now or on a retry.
      {:ok, {:post_gone, _post_id}} = gone ->
        gone

      {:ok, _drawn} ->
        Retry.once(ports, ask_if_scheduled(ports, request), fn ->
          ask_if_scheduled(ports, request)
        end)

      {:error, _failure} = failed ->
        failed
    end
  end

  # Draws the whole post, handing how the drawing ended to the ports'
  # `drawn`, for the caller to log what only the log can say.
  defp draw(%{drawn: drawn} = ports, event_id) do
    with {:ok, outcome} = drawn_post <- DrawEventPost.run(Map.delete(ports, :drawn), event_id) do
      drawn.(outcome)
      drawn_post
    end
  end

  defp ask_if_scheduled(ports, request) do
    case ports.server.get_event(request.event_id, nil) do
      {:ok, %Event{status: "scheduled"} = event} ->
        if same_date?(event.schedule, request.schedule),
          do: ask_interested(ports, event, request),
          else: {:ok, :date_moved}

      {:ok, %Event{status: status}} ->
        {:ok, {:not_scheduled, status}}

      {:error, reason} ->
        {:error, {:read_event, reason}}
    end
  end

  defp ask_interested(ports, event, request) do
    case ports.server.get_event_roster(request.event_id) do
      {:ok, roster} ->
        user_ids =
          for %{status: "interested", discord_user_id: user_id} <- roster,
              user_id != nil,
              do: user_id

        ask(ports, event, request, user_ids)

      {:error, reason} ->
        {:error, {:read_roster, reason}}
    end
  end

  # The date the domain event set, as the event has it now.
  defp same_date?(%EventSchedule{} = current, set),
    do:
      DateTime.compare(current.starts_at, set.starts_at) == :eq and
        current.time_zone == set.time_zone and current.duration_minutes == set.duration_minutes

  defp ask(_ports, _event, _request, []), do: {:ok, :nobody_to_ask}

  defp ask(ports, event, request, user_ids) do
    post_id = event.forum_post.post_id
    after_id = ConfirmRequest.lookup_after(request.occurred_at)

    case posted_since(ports, post_id, after_id, @max_pages, []) do
      {:ok, posted} ->
        asked = ConfirmRequest.asked(posted, request.event_version)

        case Enum.reject(user_ids, &MapSet.member?(asked, &1)) do
          [] -> {:ok, :asked_already}
          to_ask -> post(ports, event, request, to_ask)
        end

      :cut ->
        {:ok, :lookup_cut}

      {:error, _failure} = failed ->
        failed
    end
  end

  # The post's messages after `after_id`, a page at a time: a full page
  # may have more after it, read from its greatest ID on. At most
  # `pages_left` pages are read: past them, the lookup is cut.
  defp posted_since(_ports, _post_id, _after_id, 0 = _pages_left, _read), do: :cut

  defp posted_since(ports, post_id, after_id, pages_left, read) do
    case ports.posts.list_messages_after(post_id, after_id) do
      {:ok, page} when length(page) == @page ->
        posted_since(ports, post_id, greatest_id(page), pages_left - 1, page ++ read)

      {:ok, page} ->
        {:ok, page ++ read}

      {:error, reason} ->
        {:error, {:read_messages, reason}}
    end
  end

  # Snowflakes grow with time, compared as numbers, since one with more
  # digits is greater.
  defp greatest_id(page),
    do: page |> Enum.map(&String.to_integer(&1.id)) |> Enum.max() |> Integer.to_string()

  defp post(ports, event, request, user_ids) do
    messages =
      ConfirmRequest.messages(event.event_id, event.schedule, request.event_version, user_ids)

    posted =
      case post_each(ports, event.forum_post.post_id, messages) do
        :ok -> {:ok, {:asked, length(user_ids)}}
        # A moderator deleted the post: nobody can be asked in it, now or
        # on a retry.
        {:error, {_step, :unknown_channel}} -> {:ok, {:post_gone, event.forum_post.post_id}}
        {:error, _failure} = failed -> failed
      end

    read_again(ports, event, posted)
  end

  # A cancel or an archiving may have closed and locked the post after
  # this run read the event, and this run's posting, or its reopening of
  # the post, may have opened it again: the event is read again once the
  # request is posted, whatever its posting answered, and the whole post
  # of one cancelled or done since is drawn, which closes and locks it.
  defp read_again(ports, event, posted) do
    case ports.server.get_event(event.event_id, nil) do
      {:ok, %Event{} = current} ->
        if Event.post_closed_for_good?(current) do
          with {:ok, _outcome} <- draw(ports, event.event_id), do: posted
        else
          posted
        end

      {:error, reason} ->
        {:error, {:read_event, reason}}
    end
  end

  defp post_each(_ports, _post_id, []), do: :ok

  defp post_each(ports, post_id, [message | more] = messages) do
    case ports.posts.post_message(post_id, message) do
      :ok ->
        post_each(ports, post_id, more)

      # Discord closes a post that goes quiet, and refuses a message in it:
      # reopened, its lock left as a moderator set it, then posted in once
      # more; refused again, the run fails rather than reopen it again.
      {:error, :post_closed} ->
        case ports.posts.reopen_closed_post(post_id) do
          :ok -> post_after_reopen(ports, post_id, messages)
          {:error, reason} -> {:error, {:reopen_post, reason}}
        end

      {:error, reason} ->
        {:error, {:post_request, reason}}
    end
  end

  defp post_after_reopen(ports, post_id, [message | more]) do
    case ports.posts.post_message(post_id, message) do
      :ok -> post_each(ports, post_id, more)
      {:error, reason} -> {:error, {:post_request, reason}}
    end
  end
end
