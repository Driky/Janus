defmodule Bot.Discord.Application.DrawEventPost do
  @moduledoc """
  Draws the forum post of an event: makes sure it exists, then redraws it
  from the event as the server says it now. Every domain event handler for
  an event runs it, so the post converges on the event's current state
  whichever ran last, and runs at once for one event end with one post.

  1. It reads the event as a reader acting for no Person. One it does not
     see (a draft, or gone) has no post: nothing to do.
  2. With a post recorded, it redraws it: reopened first when it is
     closed (its lock, a moderator's or a cancel's, stays), since Discord
     refuses to edit a closed post, the status card edited in place, the
     title and tag changed only when they differ (Discord allows two
     renames in 10 minutes). The post of an event whose post ends closed
     for good (`Bot.Discord.Domain.Event.post_closed_for_good?/1`: a
     cancelled event, off, or a done one, over) is then closed and
     locked, so only moderators write in it again. A post or status
     card a moderator deleted is left as it is and reported: the
     reference is first writer wins, so no other post can be recorded
     (replacing a deleted event post is a later decision).

     Such a post never stays open after a run: once the post is open, as
     read or reopened, it is closed and locked on every way out, its
     status card gone or a step of the redraw refused included. A closed
     one the run stopped before reopening is left closed.

     The event may move on during the drawing (a second bot during an
     overlapping deploy, a Refresh racing a change), and the run's edits
     land after those of the run that drew the change. After a cancel or
     an archiving, it may reopen the post that run closed and locked, or
     find it still open and edit its card before that run closes it, and
     so redraw the status it read under the Cancelled or Done tag. After a
     date set, or a date poll opened, closed or replaced, it would leave
     what is over, such as a Vote button or the Picking a date tag, with no
     later domain event sure to redraw it. So a run that redrew the post of
     an event it read not closed for good, reopened or not, reads the event
     again once done with the post (a server call, not a Discord request),
     and one whose status or current date poll changed since
     (`Bot.Discord.Domain.Event.same_state?/2`) has its post drawn again,
     as it now is. Each change is stored before its run edits the card, so
     a run whose edit landed after that one reads the event as it now is;
     their run that comes after this run's edits draws the post itself. A
     read that fails fails the run, which runs again when the failure may
     pass; one that fails for good, or with no time left to retry, leaves
     the post to the next run for the event.

     An event may move on again during that drawing, so each one is checked
     the same way. Another drawing starts only with `attempt_time` left
     before the deadline, so that an event that keeps moving on does not
     keep the run going until it is killed: short of it, the run fails (`:out_of_time`), and the
     next run for the event draws the post. That of a cancelled or done
     event starts whatever time is left, since its post must not stay open;
     it is the last one.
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
     its first message, and recorded; a cancelled or done event's post,
     which it creates when the event was cancelled or archived before its
     post was recorded, is then closed and locked.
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
     redraw: the run says what it left and why. What it left stays until
     a sweep deletes it, or a moderator does. A later run sweeps again: a
     run at the same time that reaches the recorded post, the organizer's
     Refresh of the setup card (or Publish clicked again), which draws
     the whole post of a recorded post, or publishing's handler run again
     (a second bot during a deploy, a replayed stream message); a refusal
     for a lasting reason, such as a missing permission, repeats until
     `/setup` run again gives it back. A change to the counts, which only
     edits the status card, never sweeps.

  A run lists the forum at most twice, once to look for an unrecorded
  post and once to sweep, and reads the first message of a post at most
  once, its retry included. It makes about eight Discord and server calls
  (one more to close a cancelled or done event's post, one more, to the
  server, to read the event again once it redrew a post of an event it
  read not closed for good, and another drawing each time its status or
  date poll changed since it read it),
  whether it creates the post or redraws it, and up to about fifteen when
  another run's post won the record, plus a read for each of the bot's
  posts titled as the event and created since it other than the recorded
  one, normally none.

  A run stopped by a failure that may pass (the server away, timing out,
  failing or limiting the bot's rate; Discord failing for a moment) is run
  again once, whole, after `retry_delay` (see
  `Bot.Discord.Application.Retry`): every step is idempotent. Any other
  failure ends the run with the step it stopped at. A run has a
  deadline, the handler timeout of the stream that kills it: an attempt,
  the first or the retry, starts only with `attempt_time` left before it,
  since a kill between creating a post and recording it leaves a post
  only the next run finds. So does each read of a first message, which
  Discord's rate limits can slow: a run that runs out of time while it
  looks for the post creates none and fails, and the next run for the
  event, which finds no post recorded, goes on; one that runs out while
  it sweeps ends with the post drawn and the sweep stopped.
  """

  alias Bot.Discord.Application.Retry
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventForumPost
  alias Bot.Discord.Domain.Forum
  alias Bot.Discord.Domain.ForumPost
  alias Bot.Discord.Domain.StatusCard

  @typedoc """
  The ports it runs with: the server, of which it calls only what
  `Bot.Discord.Application.EventPostServer` names, Discord's forums and
  their posts;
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
  caller logs, and which stay until a sweep deletes them, or a moderator
  does; nothing to draw, since a reader acting for no Person does not see
  the event (a draft, or gone); or the post recorded is gone from Discord
  (a moderator deleted it, or its first message), which the caller logs,
  since no other post can be recorded; or the post drawn, but the sweep stopped,
  out of time or refused by Discord, with why, which the caller logs,
  and what it left stays until a sweep deletes it, or a moderator does.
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
  ran out of time while it looked for the post, before creating one, or
  before it drew again an event that moved on since it read it, is
  `:out_of_time`; one whose retry would not have finished in time ends
  with `{:no_time_to_retry, failure}`, the failure that stopped it.
  """
  @type failure ::
          :out_of_time
          | {:no_time_to_retry, failure()}
          | {:tag_missing, tag_name :: String.t()}
          | {:no_status_tag, status :: String.t()}
          | {step :: atom(), reason :: term()}

  @doc "Draws the post of the event `event_id` with `ports`."
  @spec run(ports(), String.t()) :: {:ok, outcome()} | {:error, failure()}
  def run(ports, event_id) do
    if time_left(ports) >= ports.attempt_time,
      do: run_with_retry(ports, event_id),
      else: {:error, :out_of_time}
  end

  @doc """
  Draws the post as `run/2` does, for a use case that draws it as one of
  its steps, handing how the drawing ended to the ports' `drawn`, for the
  caller to log what only the log can say.
  """
  @spec run_reporting(
          %{required(:drawn) => (outcome() -> term()), optional(atom()) => term()},
          String.t()
        ) :: {:ok, outcome()} | {:error, failure()}
  def run_reporting(%{drawn: drawn} = ports, event_id) do
    with {:ok, outcome} = drawn_post <- run(Map.delete(ports, :drawn), event_id) do
      drawn.(outcome)
      drawn_post
    end
  end

  # What a run learnt of the forum and keeps for the rest of it, its retry
  # included: whether the first message of each post it read carries the
  # event's post marker, which never changes; and, once it looked for the
  # event's post, the marked posts it found, or the post it created when
  # it found none. A retry records what the first attempt found or
  # created rather than look again; a post the first attempt's create made
  # although Discord did not answer is then a duplicate, which the sweep
  # deletes.
  @unscanned %{read: %{}, looked: nil}

  defp run_with_retry(ports, event_id) do
    {result, scan} = attempt(ports, event_id, @unscanned)

    Retry.once(ports, result, fn ->
      {retried, _scan} = attempt(ports, event_id, scan)
      retried
    end)
  end

  # The handler running it is killed at its timeout, which could stop a
  # run between creating a post and recording it: an attempt, the retry
  # above all, starts only with an attempt's time left.
  defp time_left(ports), do: Retry.time_left(ports)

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
        case redraw(ports, event, post) do
          {:ok, :drawn} -> sweep(ports, event, scan)
          {:ok, {:post_gone, _post_id}} = gone -> {gone, scan}
          {:error, _failure} = failed -> {failed, scan}
          {:moved_on, current} -> draw_again(ports, current, scan)
        end

      # A moderator deleted it. The reference is first writer wins, so no
      # other post could be recorded: none is created.
      {:error, :unknown_channel} ->
        {{:ok, {:post_gone, post_id}}, scan}

      {:error, reason} ->
        {{:error, {:fetch_post, reason}}, scan}
    end
  end

  # A post closed for good (a cancelled or done event's) is closed and
  # locked on every way out once it is open, as the post read says or the reopen made it: a closed one
  # the run stopped before reopening stays as it is, and Discord would
  # refuse to modify it.
  defp redraw(ports, event, %ForumPost{id: post_id} = post) do
    with {:ok, forum} <- fetch_forum(ports, event),
         {:ok, tag_ids} <- tag_ids(forum, event, post),
         :ok <- reopen(ports, post) do
      drawn =
        with {:ok, :drawn} <- edit_status_card(ports, event, post_id),
             do: retitle(ports, event, post, tag_ids)

      ports |> close(event, post_id, drawn) |> read_again(ports, event)
    else
      {:error, _failure} = failed ->
        if post.archived?, do: failed, else: close(ports, event, post_id, failed)
    end
  end

  # The event moved on since the run read it: its post is drawn as it now
  # is. An event that moves on again during each drawing would keep the run
  # going until its caller kills it, so another drawing starts only with an
  # attempt's time left. One cancelled or done is drawn whatever time is
  # left: its post must not stay open, and no drawing follows it.
  defp draw_again(ports, %Event{} = current, scan) do
    if Event.post_closed_for_good?(current) or time_left(ports) >= ports.attempt_time,
      do: ensure_post(ports, current, scan),
      else: {{:error, :out_of_time}, scan}
  end

  # The event may have moved on since the run read it, and the run's edits
  # have landed after those of the run that drew the change, whatever its
  # redraw did after. After a cancel or an archiving, it may have reopened
  # the post that run had closed and locked, or edited its card before that
  # run closed it. After a date set, or a date poll opened, closed or
  # replaced, the post shows what is over, a Vote button or the Picking a
  # date tag, with no later domain event sure to redraw it. So a run that
  # drew the post of an event it read not closed for good reads the event
  # again once done with the post, and one whose status or date poll
  # changed since has its post drawn again, as it now is. Each change is
  # stored before its run edits the card, so a run whose edit landed after
  # that one reads the event as it now is. Their run that comes after this
  # run's edits draws the post itself. A read that fails fails the run,
  # which runs again when the failure may pass.
  defp read_again(drawn, ports, %Event{} = event) do
    if Event.post_closed_for_good?(event),
      do: drawn,
      else: read_current(drawn, ports, event)
  end

  defp read_current(drawn, ports, event) do
    case ports.server.get_event(event.event_id, nil) do
      {:ok, %Event{} = current} ->
        if Event.same_state?(event, current), do: drawn, else: {:moved_on, current}

      {:error, reason} ->
        {:error, {:read_event, reason}}
    end
  end

  defp edit_status_card(ports, event, post_id) do
    case ports.posts.edit_first_message(post_id, %{embed: StatusCard.card(event)}) do
      :ok -> {:ok, :drawn}
      # A moderator deleted the status card, which can never be edited
      # again: the post is left as it is.
      {:error, :unknown_message} -> {:ok, {:post_gone, post_id}}
      {:error, reason} -> {:error, {:edit_status_card, reason}}
    end
  end

  # Discord closes a post that goes quiet, and refuses to edit a closed
  # one, so it is reopened first. Its lock stays: a moderator, or a
  # cancel or an archiving, locked it. A post closed for good is closed
  # again once drawn.
  defp reopen(ports, %ForumPost{id: post_id, archived?: true}),
    do: step(:reopen_post, ports.posts.reopen_closed_post(post_id))

  defp reopen(_ports, %ForumPost{archived?: false}), do: :ok

  # A cancelled or done event's post is closed and locked once drawn, since
  # Discord refuses to edit a closed post, and whatever stopped the
  # drawing after the post was reopened, its status card gone or a step
  # Discord refused: the post must not stay open.
  defp close(ports, %Event{} = event, post_id, drawn) do
    if Event.post_closed_for_good?(event) do
      with :ok <- step(:close_and_lock_post, ports.posts.close_and_lock_post(post_id)), do: drawn
    else
      drawn
    end
  end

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
  # the bot does not own: so whichever of the runs at the same time
  # reaches the recorded post cleans up what any of them left. A delete
  # Discord refuses does not undo the redraw: the run says which
  # duplicates it left, which stay until a sweep deletes them, or a
  # moderator does (see the moduledoc's step 5).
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
      # refusing to list or read): the run says why, and what it left stays
      # until a sweep deletes it, or a moderator does (see the moduledoc's
      # step 5).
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
    with {:ok, forum} <- fetch_forum(ports, event),
         {:ok, tag_id} <- tag_id(forum, event),
         {:ok, post_id} <-
           step(
             :create_post,
             ports.posts.create_post(
               forum.id,
               StatusCard.post_title(event),
               [tag_id],
               %{embed: StatusCard.card(event)}
             )
           ) do
      record(ports, event, post_id, :created, %{scan | looked: {:created, post_id}})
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

  # The post it created was drawn from the event as read: only closing
  # it, for a cancelled or done event, and the sweep are left to do. One
  # it found was drawn by an earlier run, from the event as it was then, and is
  # redrawn as any post recorded.
  defp recorded_post(
         ports,
         %Event{forum_post: %EventForumPost{post_id: post_id}} = recorded,
         :created,
         scan
       ) do
    case close(ports, recorded, post_id, {:ok, :drawn}) do
      {:ok, :drawn} -> sweep(ports, recorded, scan)
      {:error, _failure} = failed -> {failed, scan}
    end
  end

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
