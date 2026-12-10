defmodule Bot.Discord.Application.DrawEventPost do
  @moduledoc """
  Draws the forum post of an event: makes sure it exists, then redraws it
  from the event as the server says it now. Every domain event handler for
  an event runs it, so the post converges on the event's current state
  whichever ran last, and runs at once for one event end with one post.

  1. It reads the event as a reader acting for no Person. One it does not
     see (a draft, or gone) has no post: nothing to do.
  2. With a post recorded, it redraws it: reopened first when Discord
     closed it (its lock, a moderator's, stays; no status wants its post
     closed yet, and Done and Cancelled will change this), the status
     card edited in place, the title and tag changed only when they
     differ (Discord allows two renames in 10 minutes). The card is not
     edited when it equals the one the caller says it last sent to the
     post (see `run/3`). A post or status card a moderator deleted is
     left as it is and reported: the reference is first writer wins, so
     no other post can be recorded (replacing a deleted event post is a
     later decision).
  3. With none recorded, it looks in Discord first: the bot's posts titled
     as the event and created since the event was, open or among the most
     recently closed (one page, newest first; a post closed long ago is
     not looked for), whose status card carries the event's post marker.
     A post's snowflake and the EventId, a UUIDv7, both carry their
     creation time, so a recurring event's earlier posts of the same title
     are passed over without a read; a post that seems created up to a
     minute before the event still counts, since Discord's clock and the
     server's may differ. A run that created the post and stopped before
     recording it left it there. Found, it is recorded, then redrawn as in
     2, since an earlier run drew it; else the post is created in the
     forum fixed at publish, with the status's tag and the status card as
     its first message, and recorded.
  4. When the server recorded another post first, as when two bots of an
     overlapping deploy each created one, the event read again names it,
     and it is redrawn as in 2.
  5. Every run that reaches the recorded post (recorded before, by this
     run, or by the run that won the record) then sweeps the forum, listed
     again since another run may have created a post meanwhile: of the
     posts it would look in for an unrecorded one, those the bot owns,
     titled as the event, created since it and carrying its marker, other
     than the recorded one, are duplicates, and it deletes them. The
     recorded post is never read nor deleted, nor is a post the bot does
     not own. A post Discord says is gone, when read or deleted, was
     deleted by another run's sweep meanwhile: it carries no marker, or is
     deleted. Neither a delete Discord refuses nor a sweep that stops
     (Discord refusing to list or read, or the run out of time) undoes the
     redraw: the run says what it left and why, and the next run sweeps
     again.

  A run lists the forum at most twice, once to look for an unrecorded
  post and once to sweep, and reads the first message of a post at most
  once, its retry included. It makes about eight Discord and server calls,
  whether it creates the post or redraws it, and up to about fifteen when
  another run's post won the record, plus a read for each of the bot's
  posts titled as the event and created since it other than the recorded
  one, normally none.

  A run stopped by a failure that may pass (the server away, timing out,
  failing or limiting the bot's rate; Discord failing for a moment) is run
  again once, whole, after `retry_delay`: every step is idempotent. Any
  other failure ends the run with the step it stopped at. A run has a
  deadline, the handler timeout of the stream that kills it: an attempt,
  the first or the retry, starts only with `attempt_time` left before it,
  since a kill between creating a post and recording it leaves a post
  only the next run finds. So does each read of a first message, which
  Discord's rate limits can slow: a run that runs out of time while it
  looks for the post creates none and fails, one that runs out while it
  sweeps ends with the post drawn and the sweep stopped, and the next run
  for the event goes on.
  """

  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventForumPost
  alias Bot.Discord.Domain.Forum
  alias Bot.Discord.Domain.ForumPost
  alias Bot.Discord.Domain.StatusCard

  @typedoc """
  The ports it runs with: the server, Discord's forums and their posts;
  how long to wait, in milliseconds, before the one retry of a run a
  passing failure stopped; the deadline by which the run must be over,
  an instant of `System.monotonic_time(:millisecond)`; and the time, in
  milliseconds, an attempt is given: one is started only with at least
  that much left before the deadline.
  """
  @type ports :: %{
          server: module(),
          forums: module(),
          posts: module(),
          retry_delay: non_neg_integer(),
          deadline: integer(),
          attempt_time: non_neg_integer()
        }

  @typedoc """
  How a run ended: the post drawn; the post drawn, but duplicates of it
  left in the forum whose delete Discord refused, with why, which the
  caller logs and the next run deletes; nothing to draw, since a reader
  acting for no Person does not see the event (a draft, or gone); or the
  post recorded is gone from Discord (a moderator deleted it, or its
  first message), which the caller logs, since no other post can be
  recorded; or the post drawn, but the sweep stopped, out of time or
  refused by Discord, with why, which the caller logs and the next run
  sweeps again.
  """
  @type outcome ::
          :drawn
          | {:duplicates_left, [{post_id :: String.t(), reason :: term()}]}
          | {:sweep_stopped, failure()}
          | :not_published
          | {:post_gone, post_id :: String.t()}

  @typedoc """
  Why a run failed: the forum lacks the tag of the event's status, which
  someone renamed or deleted, and running `/setup` again puts back
  (`{:tag_missing, name}`); the event has no post and a status with no
  tag (Took place), while a locked forum requires one on every post
  (`{:no_status_tag, status}`); or the step the server or Discord
  refused, and why. A run past its deadline before it started, or that
  ran out of time while it looked for the post, before creating one, is
  `:out_of_time`; one whose retry would not have finished in time ends
  with `{:no_time_to_retry, failure}`, the failure that stopped it.
  """
  @type failure ::
          :out_of_time
          | {:no_time_to_retry, failure()}
          | {:tag_missing, tag_name :: String.t()}
          | {:no_status_tag, status :: String.t()}
          | {step :: atom(), reason :: term()}

  @typedoc """
  The status card last sent to the event's post, with that post's ID, or
  `nil` when the caller does not know it.
  """
  @type sent_card :: {post_id :: String.t(), StatusCard.t()} | nil

  @doc "Draws the post of the event `event_id` with `ports`."
  @spec run(ports(), String.t()) :: {:ok, outcome()} | {:error, failure()}
  def run(ports, event_id) do
    with {:ok, outcome, _sent_card} <- run(ports, event_id, nil), do: {:ok, outcome}
  end

  @doc """
  Draws the post of the event `event_id` with `ports`, as `run/2` does,
  but leaves the status card unedited when it equals `sent_card`, the
  card last sent to that post. Gives back, with how the run ended, the
  card the post shows as far as the run knows.
  """
  @spec run(ports(), String.t(), sent_card()) ::
          {:ok, outcome(), sent_card()} | {:error, failure()}
  def run(ports, event_id, sent_card) do
    if time_left(ports) >= ports.attempt_time,
      do: run_with_retry(ports, event_id, sent_card),
      else: {:error, :out_of_time}
  end

  # What a run learnt of the forum and keeps for the rest of it, its retry
  # included: whether the first message of each post it read carries the
  # event's post marker, which never changes; and, once it looked for the
  # event's post, the marked posts it found, or the post it created when
  # it found none. A retry records what the first attempt found or
  # created rather than look again; a post the first attempt's create made
  # although Discord did not answer is then a duplicate, which the sweep
  # deletes. It also keeps the status card last sent to the post, as far
  # as it knows, with that post's ID.
  @unscanned %{read: %{}, looked: nil, sent: nil}

  defp run_with_retry(ports, event_id, sent_card) do
    case attempt(ports, event_id, %{@unscanned | sent: sent_card}) do
      {{:error, {_step, reason} = failure}, scan} ->
        cond do
          not passing?(reason) ->
            {:error, failure}

          time_left(ports) < ports.retry_delay + ports.attempt_time ->
            {:error, {:no_time_to_retry, failure}}

          true ->
            Process.sleep(ports.retry_delay)
            ports |> attempt(event_id, scan) |> with_sent_card()
        end

      result ->
        with_sent_card(result)
    end
  end

  defp with_sent_card({{:ok, outcome}, %{sent: sent}}), do: {:ok, outcome, sent}
  defp with_sent_card({{:error, _failure} = failed, _scan}), do: failed

  # The handler running it is killed at its timeout, which could stop a
  # run between creating a post and recording it: an attempt, the retry
  # above all, starts only with an attempt's time left.
  defp time_left(%{deadline: deadline}), do: deadline - System.monotonic_time(:millisecond)

  # A failure a moment later may not meet: the server away, timing out,
  # failing or limiting the bot's rate, Discord failing for a moment, or
  # the bot still connecting to Discord.
  defp passing?(:unavailable), do: true
  defp passing?({:discord_unavailable, _error}), do: true
  defp passing?(:bot_user_unknown), do: true
  defp passing?(_reason), do: false

  # Each step from here takes what the run learnt of the forum and gives
  # back its result with what it learnt.
  defp attempt(%{server: server} = ports, event_id, scan) do
    case server.get_event(event_id, nil) do
      {:ok, %Event{} = event} -> ensure_post(ports, event, scan)
      {:error, :not_found} -> {{:ok, :not_published}, scan}
      {:error, reason} -> {{:error, {:read_event, reason}}, scan}
    end
  end

  # No post recorded: Discord is looked in first, else the post is
  # created; either is then recorded.
  defp ensure_post(ports, %Event{forum_post: %EventForumPost{post_id: nil}} = event, scan) do
    case look(ports, event, scan) do
      {{:ok, {:found, [post_id | _more]}}, scan} -> record(ports, event, post_id, :found, scan)
      {{:ok, {:found, []}}, scan} -> create_post(ports, event, scan)
      {{:ok, {:created, post_id}}, scan} -> record(ports, event, post_id, :created, scan)
      failed -> failed
    end
  end

  # A post recorded: redrawn in place, then the bot's other posts of the
  # event swept away.
  defp ensure_post(ports, %Event{forum_post: %EventForumPost{post_id: post_id}} = event, scan) do
    case ports.posts.fetch_post(post_id) do
      {:ok, post} ->
        case redraw(ports, event, post, scan) do
          {{:ok, :drawn}, scan} -> sweep(ports, event, scan)
          gone_or_failed -> gone_or_failed
        end

      # A moderator deleted it. The reference is first writer wins, so no
      # other post could be recorded: none is created.
      {:error, :unknown_channel} ->
        {{:ok, {:post_gone, post_id}}, scan}

      {:error, reason} ->
        {{:error, {:fetch_post, reason}}, scan}
    end
  end

  defp redraw(ports, event, %ForumPost{id: post_id} = post, scan) do
    card = StatusCard.card(event)

    with {:ok, forum} <- fetch_forum(ports, event),
         {:ok, tag_ids} <- tag_ids(forum, event, post),
         :ok <- reopen(ports, post) do
      case edit_status_card(ports, post_id, card, scan) do
        :ok -> {retitle(ports, event, post, tag_ids), %{scan | sent: {post_id, card}}}
        # A moderator deleted the status card, which can never be edited
        # again: the post is left as it is.
        {:error, :unknown_message} -> {{:ok, {:post_gone, post_id}}, scan}
        # The edit may have reached Discord all the same: the card the post
        # shows is no longer known.
        {:error, reason} -> {{:error, {:edit_status_card, reason}}, %{scan | sent: nil}}
      end
    else
      {:error, _failure} = failed -> {failed, scan}
    end
  end

  # A card equal to the one last sent to the post is not sent again.
  defp edit_status_card(_ports, post_id, card, %{sent: {post_id, card}}), do: :ok

  defp edit_status_card(ports, post_id, card, _scan),
    do: ports.posts.edit_first_message(post_id, %{embed: card})

  # Discord closes a post that goes quiet, and refuses to edit a closed
  # one, so it is reopened first. Its lock stays: a moderator locked it.
  # No status wants its post closed yet; Done and Cancelled will, and
  # change this.
  defp reopen(ports, %ForumPost{id: post_id, archived?: true}),
    do: step(:reopen_post, ports.posts.reopen_closed_post(post_id))

  defp reopen(_ports, %ForumPost{archived?: false}), do: :ok

  # Discord allows two renames of a channel in 10 minutes, and Nostrum
  # would wait out the limit, so a post already right is left alone.
  defp retitle(ports, event, %ForumPost{id: post_id} = post, tag_ids) do
    title = StatusCard.post_title(event)

    if post.name == title and Enum.sort(post.applied_tag_ids) == Enum.sort(tag_ids) do
      {:ok, :drawn}
    else
      with :ok <- step(:edit_post, ports.posts.edit_post(post_id, title, tag_ids)),
           do: {:ok, :drawn}
    end
  end

  # The tags the post carries: its status's tag, or, for a status with no
  # tag (Took place), the ones it has.
  defp tag_ids(forum, event, post) do
    case StatusCard.tag(event) do
      {:ok, _name} -> with {:ok, tag_id} <- tag_id(forum, event), do: {:ok, [tag_id]}
      :none -> {:ok, post.applied_tag_ids}
    end
  end

  # The bot's posts of the event other than the one recorded are
  # duplicates (a run's that lost the record, or one a killed run left
  # unrecorded) and are deleted. The recorded one never is, nor a post
  # the bot does not own: so whichever run reaches the recorded post
  # cleans up what any run left. A delete Discord refuses does not undo
  # the redraw: the run says which duplicates it left, and the next run
  # tries them again.
  defp sweep(ports, %Event{forum_post: %EventForumPost{post_id: recorded_id}} = event, scan) do
    case marked_posts(ports, event, recorded_id, scan) do
      {{:ok, marked}, scan} ->
        left =
          for post_id <- marked,
              {:error, reason} <- [ports.posts.delete_post(post_id)],
              # Another run's sweep deleted it first.
              reason != :unknown_channel,
              do: {post_id, reason}

        case left do
          [] -> {{:ok, :drawn}, scan}
          [_ | _] -> {{:ok, {:duplicates_left, left}}, scan}
        end

      # The post is drawn whatever stopped the sweep (out of time, Discord
      # refusing to list or read): the next run sweeps again.
      {{:error, failure}, scan} ->
        {{:ok, {:sweep_stopped, failure}}, scan}
    end
  end

  # A post's creation time is Discord's clock, the event's the server's:
  # a post that seems created up to this long, in milliseconds, before its
  # event can still be its post.
  @clock_skew 60_000

  # The IDs of the bot's posts titled as the event, open or recently closed
  # (one page of the closed ones, newest first: a post closed long ago is
  # not looked for), created since the event was, other than the post
  # `recorded_id` (nil while none is), whose first message carries the
  # event's post marker, in the order listed.
  defp marked_posts(ports, %Event{forum_post: forum_post} = event, recorded_id, scan) do
    forum_id = forum_post.forum_channel_id

    with {:ok, bot_user_id} <- step(:bot_user, ports.forums.bot_user_id()),
         {:ok, open_posts} <-
           step(:list_open_posts, ports.posts.list_open_posts(event.discord_server_id, forum_id)),
         {:ok, closed_posts} <-
           step(:list_closed_posts, ports.posts.list_recent_closed_posts(forum_id)) do
      title = StatusCard.post_title(event)
      created_since = Event.created_at(event) - @clock_skew

      (open_posts ++ closed_posts)
      |> Enum.filter(
        &(&1.owner_id == bot_user_id and &1.name == title and &1.id != recorded_id and
            ForumPost.created_at(&1) >= created_since)
      )
      |> Enum.uniq_by(& &1.id)
      |> marked(ports, StatusCard.post_marker(event.event_id), scan)
    else
      {:error, _failure} = failed -> {failed, scan}
    end
  end

  # The IDs of those of `posts` whose status card carries `marker`, each
  # first message read once in a run.
  defp marked(posts, ports, marker, %{read: read} = scan) do
    posts
    |> Enum.reduce_while({:ok, [], read}, fn post, {:ok, marked, read} ->
      case marker_read(ports, post.id, marker, read) do
        {:ok, true, read} -> {:cont, {:ok, [post.id | marked], read}}
        {:ok, false, read} -> {:cont, {:ok, marked, read}}
        {:error, failure, read} -> {:halt, {:error, failure, read}}
      end
    end)
    |> case do
      {:ok, marked, read} -> {{:ok, Enum.reverse(marked)}, %{scan | read: read}}
      {:error, failure, read} -> {{:error, failure}, %{scan | read: read}}
    end
  end

  # Whether the first message of the post `post_id` carries `marker`, as
  # the run read it before, or else as Discord says now. A read can be
  # slow (Nostrum waits out Discord's rate limits), so one starts only with
  # an attempt's time left, as an attempt does: a run that looks for the
  # post must still have time to create and record it.
  defp marker_read(ports, post_id, marker, read) do
    case Map.fetch(read, post_id) do
      {:ok, marked?} ->
        {:ok, marked?, read}

      :error ->
        if time_left(ports) >= ports.attempt_time,
          do: read_marker(ports, post_id, marker, read),
          else: {:error, :out_of_time, read}
    end
  end

  defp read_marker(ports, post_id, marker, read) do
    case step(:fetch_first_message, ports.posts.fetch_first_message(post_id)) do
      {:ok, %{footer: footer}} ->
        {:ok, footer == marker, Map.put(read, post_id, footer == marker)}

      # A post whose first message is gone carries no marker, nor one gone
      # itself: another run's sweep may have deleted it since this run
      # listed the forum.
      {:error, {_step, refusal}} when refusal in [:unknown_message, :unknown_channel] ->
        {:ok, false, Map.put(read, post_id, false)}

      {:error, failure} ->
        {:error, failure, read}
    end
  end

  # What the run knows of the event's post while none is recorded: the
  # marked posts it found, or the post it created. It looks in the forum
  # once in a run.
  defp look(ports, event, %{looked: nil} = scan) do
    case marked_posts(ports, event, nil, scan) do
      {{:ok, marked}, scan} -> {{:ok, {:found, marked}}, %{scan | looked: {:found, marked}}}
      failed -> failed
    end
  end

  defp look(_ports, _event, %{looked: looked} = scan), do: {{:ok, looked}, scan}

  defp create_post(ports, event, scan) do
    card = StatusCard.card(event)

    with {:ok, forum} <- fetch_forum(ports, event),
         {:ok, tag_id} <- tag_id(forum, event),
         {:ok, post_id} <-
           step(
             :create_post,
             ports.posts.create_post(
               forum.id,
               StatusCard.post_title(event),
               [tag_id],
               %{embed: card}
             )
           ) do
      record(ports, event, post_id, :created, %{
        scan
        | looked: {:created, post_id},
          sent: {post_id, card}
      })
    else
      {:error, _failure} = failed -> {failed, scan}
    end
  end

  # The server keeps the first post recorded. Once this run's is, the
  # sweep deletes any other the bot left. When another won, the event read
  # again names the winner, which is redrawn, and the sweep that follows
  # deletes the post this run recorded in vain, so the forum ends with one
  # post.
  defp record(ports, %Event{event_id: event_id} = event, post_id, how, scan) do
    case ports.server.record_forum_post(event_id, post_id) do
      {:ok, _recorded} -> recorded_post(ports, with_post(event, post_id), how, scan)
      {:error, :conflict} -> another_post_won(ports, event_id, scan)
      {:error, reason} -> {{:error, {:record_post, reason}}, scan}
    end
  end

  # The post it created was drawn from the event as read: only the sweep
  # is left to do. One it found was drawn by an earlier run, from the
  # event as it was then, and is redrawn as any post recorded.
  defp recorded_post(ports, recorded, :created, scan), do: sweep(ports, recorded, scan)
  defp recorded_post(ports, recorded, :found, scan), do: ensure_post(ports, recorded, scan)

  # The event as read, with the post this run recorded: the sweep keeps
  # the post it knows it recorded, whatever else the answer says.
  defp with_post(%Event{forum_post: forum_post} = event, post_id),
    do: %{event | forum_post: %{forum_post | post_id: post_id}}

  defp another_post_won(ports, event_id, scan) do
    case step(:read_event, ports.server.get_event(event_id, nil)) do
      {:ok, %Event{} = current} -> ensure_post(ports, current, scan)
      {:error, _failure} = failed -> {failed, scan}
    end
  end

  defp fetch_forum(ports, %Event{forum_post: forum_post}),
    do: step(:fetch_forum, ports.forums.fetch_forum(forum_post.forum_channel_id))

  # The forum's tag of the event's status, found by the name the lock gives
  # it. Someone may have renamed or deleted it since /setup, which puts it
  # back. A status with no tag (Took place) has none to create a post with,
  # which a locked forum requires.
  defp tag_id(%Forum{available_tags: tags}, %Event{} = event) do
    case StatusCard.tag(event) do
      {:ok, name} -> find_tag(tags, name)
      :none -> {:error, {:no_status_tag, event.status}}
    end
  end

  defp find_tag(tags, name) do
    case Enum.find(tags, &(&1.name == name)) do
      %{id: tag_id} -> {:ok, tag_id}
      nil -> {:error, {:tag_missing, name}}
    end
  end

  # A port's answer, its failure tagged with the step it stopped at.
  defp step(_step, :ok), do: :ok
  defp step(_step, {:ok, value}), do: {:ok, value}
  defp step(step, {:error, reason}), do: {:error, {step, reason}}
end
