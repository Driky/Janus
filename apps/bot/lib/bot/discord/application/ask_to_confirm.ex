defmodule Bot.Discord.Application.AskToConfirm do
  @moduledoc """
  Asks everyone Interested in an event whose date was set to confirm,
  once its `EventScheduled` reaches the bot, or to confirm again once an
  `EventRescheduled` moved it, which turned everyone Going back to
  Interested: the confirm request (`Bot.Discord.Domain.ConfirmRequest`),
  a reply in the event post that says the date is set, or that it
  changed, as the request's `why` says, gives it, mentions each participant Interested
  now who has a Discord account, and offers the status card's Going and
  Can't make it. A web-only Person is not asked here: email reaches web-only
  Persons once it exists. A participant Going has confirmed already.

  1. It draws the whole post first (`Bot.Discord.Application.DrawEventPost`),
     which makes its tag Scheduled and its status card show the date
     fixed, with Going: no later domain event redraws the tag. A drawing
     that fails fails the run; a post a moderator deleted, which no other
     post can replace, is nothing to ask in (`{:post_gone, post_id}`).
  2. The domain event may be handled long after the date was set (a
     replay, the retry of a frozen Event, a bot down or lagging), so it
     reads the event again as it is now: one no longer scheduled
     (cancelled, took place, ...) asks nobody (`{:not_scheduled, status}`),
     nor one whose date a later domain event set (`:superseded`): the
     server numbers the event's date with the Event version of the domain
     event that set it (`schedule_event_version`), and the request asks
     only when that is its own. A later change asks for itself, even one
     that set the same date again (a date moved away and back), so
     everyone Interested is mentioned once for one date. An event
     scheduled before the server kept the number has none, and asks
     nobody: no request can be waiting for it, since the domain events
     that ask came with the number.
  3. It reads the roster for no Person (`get_event_roster`): nobody
     Interested with a Discord account asks nobody (`:nobody_to_ask`).
  4. A replay of the same domain event must never ask twice, nor may two
     runs at once (two bots of an overlapping deploy, both live on the
     stream), so the server records each confirm request, a one-time
     effect of the bot's consumer named by the domain event's Event and
     Event version (`c:Bot.Discord.Application.ConfirmServer.claim_one_time_effect/3`).
     The run claims it, as `claimant`, for `claim_lease`, and the server
     answers in one statement, so two claims at once never both take it:
     - `:first`: no run claimed it, so none posted any of it: the run asks
       everyone, reading no message of the post.
     - `:resumed`: a run claimed it and never completed it (killed at its
       timeout, its bot stopped, a failure), its lease over, or the run is
       this one trying once more: it may have posted part of the request,
       so the run looks in the post for the bot's own messages carrying
       the marker of the domain event's Event version and asks only those
       they did not ask; everyone asked already asks nobody
       (`:asked_already`). The server answers when a run first claimed the
       request, at the database's time, the earliest any of it can have
       been posted, however long its Event was frozen before: the lookup
       reads the post from a minute before then
       (`ConfirmRequest.lookup_after/1`), a page of 100 at a time, on past
       a full page, and at most 5 pages, the 500 messages posted first
       after it. A first run posts seconds after its claim, so in the first
       page, unless 500 messages were posted between that claim and the
       resume, in practice never. Past the bound the run cannot tell whom it
       asked, and asks everyone it did not find asked
       (`{:asked_past_cut, count}`, which the caller logs): a mention twice
       is better than a request lost for good. A request a moderator
       deleted is not found, and those it asked are asked again.
     - `:held`: another run holds it, its lease not over, and may be
       posting it now: the run posts nothing and fails
       (`{:claim_request, :held}`), which freezes the Event; the server's
       retry comes after the lease is over, and finds the request
       completed or resumes it.
     - `:completed`: a run posted it whole: the run asks nobody
       (`:asked_already`).
  5. It posts the request, split over as many messages as Discord's 2000
     characters need, each a whole request: `{:asked, count}`, how many it
     asked. Discord refuses a message in a post closed for quiet: the post
     is reopened, its lock left as a moderator set it, and the message
     posted once more, a second refusal failing the run. A post a moderator
     deleted meanwhile, met by the lookup or the posting, asks nobody,
     failing nothing. Once the last message is posted, or the lookup found
     everyone asked, the request is completed on the server, so no later
     run posts any of it; a completion that fails fails the run, whose
     retry completes it.
  6. A cancel or an archiving may have closed and locked the post after the
     run read the event, and its posting or reopening may have opened it
     again: the event is read again once the request is posted and
     completed, whatever the posting answered, and the whole post of one
     cancelled or done since is drawn, which closes and locks it. A read
     that fails for good, or again after the one retry of a failure that
     may pass, keeps the run's outcome: the request is asked, and only the
     check is missing, which goes to the ports' `not_read_again`, for the
     caller to warn. After a posting that failed, the event is read once
     and not retried, the run's own retry reading it anew, so that the
     read's retry cannot spend the time the run's needs.

  A step the server or Discord refuses fails the run with the step and why;
  one that may pass runs steps 2 to 6 once more, whole, after
  `retry_delay` (`Bot.Discord.Application.Retry`): its claim, by the same
  claimant, is resumed, and the lookup makes that retry post only what the
  first attempt did not. A run killed between two messages leaves part of
  the request posted, claimed and not completed: the Event's retry, once
  the lease is over, resumes it, its lookup finding that part, and posts
  the rest. How each drawing ended goes to
  the ports' `drawn`, for the caller to log what only the log can say.
  """

  alias Bot.Discord.Application.DrawEventPost
  alias Bot.Discord.Application.Retry
  alias Bot.Discord.Domain.ConfirmRequest
  alias Bot.Discord.Domain.Event

  # The name the server records the confirm request of a domain event
  # under, as one of the bot's one-time effects.
  @effect "confirm_request"

  # The most messages Discord gives in a page.
  @page 100

  # The most pages a lookup for the request reads: the 500 messages posted
  # first after the domain event.
  @max_pages 5

  @typedoc """
  The ports it runs with: those of `Bot.Discord.Application.DrawEventPost`,
  with a server that also reads the event's roster and claims and
  completes the request (`Bot.Discord.Application.ConfirmServer`), and
  posts that also post a reply and read a post's messages
  (`c:Bot.Discord.Application.ForumPosts.post_message/2`,
  `c:Bot.Discord.Application.ForumPosts.read_messages_after/2`);
  `claimant`, the name this run claims the request under, its own, and
  `claim_lease`, how long a claim holds it, in milliseconds; `drawn`,
  which gets how each drawing of the post ended; and `not_read_again`,
  which gets why the event could not be read again once the request was
  posted.
  """
  @type ports :: %{
          server: module(),
          forums: module(),
          posts: module(),
          retry_delay: non_neg_integer(),
          deadline: integer(),
          attempt_time: non_neg_integer(),
          claimant: String.t(),
          claim_lease: pos_integer(),
          drawn: (DrawEventPost.outcome() -> term()),
          not_read_again: (failure() -> term())
        }

  @typedoc """
  The domain event the request is for: why it asks
  (`t:Bot.Discord.Domain.ConfirmRequest.why/0`: the date set by an
  `EventScheduled`, or moved by an `EventRescheduled`), the event, the Event version the domain event
  produced, and the schedule it set.
  """
  @type request :: %{
          why: ConfirmRequest.why(),
          event_id: String.t(),
          event_version: pos_integer(),
          schedule: %{
            starts_at: DateTime.t(),
            time_zone: String.t(),
            duration_minutes: pos_integer()
          }
        }

  @typedoc "How a run ended with nothing failed (see the steps above)."
  @type outcome ::
          {:asked | :asked_past_cut, pos_integer()}
          | :asked_already
          | :nobody_to_ask
          | :superseded
          | {:not_scheduled, status :: String.t()}
          | {:post_gone, post_id :: String.t()}

  @typedoc """
  Why a run failed: the drawing's failure, the step the server or Discord
  refused, and why, or a failure that may pass with no time left to retry.
  """
  @type failure ::
          DrawEventPost.failure()
          | {:read_event
             | :read_roster
             | :claim_request
             | :complete_request
             | :read_messages
             | :post_request
             | :reopen_post, reason :: term()}
          | {:no_time_to_retry, failure()}

  @doc "Asks those Interested in the event of `request` to confirm, with `ports`."
  @spec run(ports(), request()) :: {:ok, outcome()} | {:error, failure()}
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
        if event.schedule_event_version == request.event_version,
          do: ask_interested(ports, event, request),
          else: {:ok, :superseded}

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

  defp ask(_ports, _event, _request, []), do: {:ok, :nobody_to_ask}

  defp ask(ports, event, request, user_ids) do
    case ports.server.claim_one_time_effect(
           effect_of(request),
           ports.claimant,
           ports.claim_lease
         ) do
      # No run claimed it before: none can have posted any of it.
      {:ok, :first} ->
        post(ports, event, request, user_ids, :asked)

      # Another run may be posting it right now.
      {:ok, :held} ->
        {:error, {:claim_request, :held}}

      {:ok, :completed} ->
        {:ok, :asked_already}

      # A run claimed it and never completed it: it may have posted part.
      {:ok, {:resumed, first_claimed_at}} ->
        ask_missing(ports, event, user_ids, request, first_claimed_at)

      {:error, reason} ->
        {:error, {:claim_request, reason}}
    end
  end

  # The confirm request of the domain event, as the server records it.
  defp effect_of(request),
    do: %{effect: @effect, event_id: request.event_id, event_version: request.event_version}

  defp ask_missing(ports, event, user_ids, request, first_claimed_at) do
    post_id = event.forum_post.post_id
    after_id = ConfirmRequest.lookup_after(first_claimed_at)

    case posted_since(ports, post_id, after_id, @max_pages, []) do
      {:ok, posted} -> ask_not_asked(ports, event, request, user_ids, posted, :asked)
      # Past its bound the lookup cannot tell whom the request asked: it
      # asks everyone not found asked, a mention twice being better than
      # a request lost for good.
      {:cut, read} -> ask_not_asked(ports, event, request, user_ids, read, :asked_past_cut)
      # A moderator deleted the post: nobody can be asked in it, now or on
      # a retry.
      {:error, {_step, :unknown_channel}} -> {:ok, {:post_gone, post_id}}
      {:error, _failure} = failed -> failed
    end
  end

  defp ask_not_asked(ports, event, request, user_ids, posted, asked_as) do
    asked = ConfirmRequest.asked(posted, request.event_version)

    case Enum.reject(user_ids, &MapSet.member?(asked, &1)) do
      [] -> completed(ports, request, :asked_already)
      to_ask -> post(ports, event, request, to_ask, asked_as)
    end
  end

  # The post's messages after `after_id`, a page at a time: a full page
  # may have more after it, read from its greatest ID on. At most
  # `pages_left` pages are read: past them, the lookup is cut, with the
  # messages it read.
  defp posted_since(_ports, _post_id, _after_id, 0 = _pages_left, read), do: {:cut, read}

  defp posted_since(ports, post_id, after_id, pages_left, read) do
    case ports.posts.read_messages_after(post_id, after_id) do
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

  defp post(ports, event, request, user_ids, asked_as) do
    messages =
      ConfirmRequest.messages(
        request.why,
        event.event_id,
        event.schedule,
        request.event_version,
        user_ids
      )

    posted =
      case post_each(ports, event.forum_post.post_id, messages) do
        :ok ->
          completed(ports, request, {asked_as, length(user_ids)})

        # A moderator deleted the post: nobody can be asked in it, now or
        # on a retry.
        {:error, {_step, :unknown_channel}} ->
          {:ok, {:post_gone, event.forum_post.post_id}}

        {:error, _failure} = failed ->
          failed
      end

    read_again(ports, event, posted)
  end

  # The request is posted whole: recorded so, no later run posts any of
  # it again. A completion that fails fails the run, which a retry
  # completes, its lookup finding the request posted.
  defp completed(ports, request, outcome) do
    case ports.server.complete_one_time_effect(effect_of(request)) do
      :ok -> {:ok, outcome}
      {:error, reason} -> {:error, {:complete_request, reason}}
    end
  end

  # A cancel or an archiving may have closed and locked the post after
  # this run read the event, and this run's posting, or its reopening of
  # the post, may have opened it again: the event is read again once the
  # request is posted, with one retry of a failure that may pass, and the
  # whole post of one cancelled or done since is drawn, which closes and
  # locks it.
  defp read_again(ports, event, {:ok, _outcome} = posted) do
    case Retry.once(ports, read_event(ports, event), fn -> read_event(ports, event) end) do
      {:ok, %Event{} = current} ->
        if Event.post_closed_for_good?(current),
          do: drawn_again(ports, event, posted),
          else: posted

      # Whatever the posting did stays done, the request completed when
      # it was asked whole: only whether a cancel meanwhile needs the post
      # closed again is left unchecked, which the caller logs.
      {:error, failure} ->
        ports.not_read_again.(failure)
        posted
    end
  end

  # A posting that failed fails the run, which its caller may try once
  # more, whole: the event is read once, not retried, lest that retry
  # spend the time the run's needs. The read is still made, since the
  # failure may have come after the post was reopened; a read that fails
  # leaves the run's failure as it is, its retry reading the event anew.
  defp read_again(ports, event, {:error, _failure} = posted) do
    case read_event(ports, event) do
      {:ok, %Event{} = current} ->
        if Event.post_closed_for_good?(current),
          do: drawn_again(ports, event, posted),
          else: posted

      {:error, _not_read} ->
        posted
    end
  end

  # A read of the event, a refusal named by its step, for the one retry
  # of a failure that may pass.
  defp read_event(ports, event) do
    with {:error, reason} <- ports.server.get_event(event.event_id, nil),
         do: {:error, {:read_event, reason}}
  end

  defp drawn_again(ports, event, posted) do
    with {:ok, _outcome} <- draw(ports, event.event_id), do: posted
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
