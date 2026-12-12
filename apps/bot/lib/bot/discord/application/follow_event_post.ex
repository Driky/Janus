defmodule Bot.Discord.Application.FollowEventPost do
  @moduledoc """
  Makes a Person who declared interest in an event follow its forum post,
  so the mentions, milestones, digests and poll bumps posted in it reach
  them. The status card's text is edited to mention them, the mention
  resolving for them alone, then edited back to none, resolving none (see
  `Bot.Discord.Domain.Following`): the Person follows from the first edit
  on, no message is added, the post is not bumped, and an edit notifies
  nobody. Only the text is edited, never the card's embed or buttons, so
  a follow never undoes a redraw of the card that ran meanwhile.

  A follow runs while it still makes sense: the domain event may be
  handled long after the click, by a replay or by the server's retry of
  a frozen event, hours later.

  1. It reads the event as a reader acting for no Person. One it does not
     see (a draft, or gone) has no post: nothing to follow. A cancelled
     event's post is closed and locked, and reopening it so someone
     follows an event that is off would be wrong: nothing to follow. So
     is a done event's, over for good (`Event.post_closed_for_good?/1`),
     which takes no more interest either. Its recorded post is read all
     the same, one Discord request, since an
     earlier follow may have reopened it and stopped before it closed it
     again: found open, it has its whole post drawn by
     `Bot.Discord.Application.DrawEventPost`, which closes and locks it;
     found gone, a moderator deleted it, and nothing is left to close.
     This run did not reopen that post, and closing a cancelled or done
     event's post is the `EventCancelled` or `EventArchived` handler's
     job, which logs a failure and moves on: so a read of the post refused, or a drawing of an open
     post that fails, does not fail the follow, which reports it
     (`:cancelled_post_not_closed`) for the caller to warn of. An event
     that took place or is settling up takes no more interest, and its
     post was likely closed for quiet long ago: nothing to follow either.
  2. It reads the Person's Discord account. No Person has the PersonId (a
     merge of two Persons will leave one gone), or the Person has no
     Discord account (a web-only Person): nothing to follow.
  3. It reads the Person's own participation status, from their personal
     event view: one no longer on the roster (neither Interested nor
     Going) follows nothing.
  4. An event with no post recorded has its whole post drawn by
     `Bot.Discord.Application.DrawEventPost` first, as every handler for
     an event makes sure its post exists, then the follow runs again; an
     event that still names no post then fails it (`:post_not_recorded`).
  5. A Person already a member of the post's thread follows it: the
     edits would change nothing, so none is made (`:follows_already`),
     which spares the post's edits a burst of Going clicks on a confirm
     request would spend. It takes one read of the thread's member
     (`c:Bot.Discord.Application.ForumPosts.member_of_post/2`), on another
     of Discord's rate limits than the post's edits; a read that fails, or
     says they are not a member, goes on to the edits, the read being an
     economy, not a check the follow relies on.
  6. The mention: a post Discord closed for quiet is not read first to
     find it closed: Discord refuses the edit of a message in a closed
     post (`:post_closed`), and on that refusal the post is reopened, its
     lock left as a moderator set it, and the mention edited once more; a
     second refusal fails the follow rather than reopen the post again.
     A post or status card a moderator deleted is reported, not failed:
     the reference is first writer wins, so no other post can be
     recorded, and nobody can follow this one, now or on a retry.
  7. The mention edited away. The Person follows already, so a refusal
     here does not fail the follow: the redraw of the card that the
     `RosterChanged` recorded after `InterestDeclared` asks for sends an
     empty text, which clears the mention. The caller logs what was left.
  8. The follow may have read the event before it was cancelled: the post
     it reopened may be the one the cancel's run closed and locked, and
     its edits of the open post may land after the cancel's run drew it
     and before that run closes it. So once the edits are done, whatever
     the clearing answered, and on every way out once it reopened the
     post, a failed mention included, it reads the event again, and has
     the whole post of one cancelled or done since drawn by
     `DrawEventPost`, which closes and locks it, as
     `Bot.Discord.Application.UpdateStatusCard` does; a follow that failed
     on an event cancelled since then has nothing left to follow and ends
     as `:cancelled`, one done since as `:no_longer_open`. An event gone by
     then has no post left to close. Should that read fail, the follow
     fails, and whichever run comes next, its own retry or the server's
     retry of the frozen event, reads the event cancelled and so reads
     its post and closes it as in 1, so a cancelled event's post a follow
     reopened never stays open while the bot can read and close it. Only
     a cancel's post is closed again: a post Discord closed for quiet,
     which a failed attempt reopened, stays open when the next attempt
     ends with nothing to follow (the Person no longer on the roster, the
     event no longer taking interest, or gone), until Discord closes it
     again for quiet.

  Any read the follow needs that the server refuses, and a mention or
  reopen Discord refuses, fail the follow with the step and why. Each
  attempt, the first included, starts only with an attempt's time left
  before the deadline (`:no_time_to_follow` otherwise), since the stream
  kills the handler at its timeout, maybe between the mention and its
  clearing. A follow stopped by a failure that may pass is run again
  once, whole, the retry started only with an attempt's time left (see
  `Bot.Discord.Application.Retry`): every step is idempotent. A drawing it
  hands over keeps its own rules, and its failure is the follow's, but
  for the closing of a cancelled event's post the follow did not reopen
  (see 1); how each drawing ended goes to the ports' `drawn`, for the
  caller to log what only the log can say.

  A Person still on the roster who left the post themselves is made to
  follow it again by a replay of their `InterestDeclared`, as any mention
  of them in the post would (an open point of the follow-system-line
  spike, for the "Someone leaves the event post" policy).
  """

  alias Bot.Discord.Application.ClosedForGoodPost
  alias Bot.Discord.Application.DrawEventPost
  alias Bot.Discord.Application.Retry
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventForumPost
  alias Bot.Discord.Domain.Following
  alias Bot.Discord.Domain.PersonalEventView

  # The statuses past the point where the event takes interest, cancelled
  # aside: declaring interest is refused then.
  @no_longer_open ["took_place", "settling_up", "done"]

  # The participation statuses of the roster, as `PersonalEventView`'s
  # `participation_status` names them: Interested and Going. `declined`,
  # a Person who answered Can't make it, and `withdrawn`, a participant
  # who withdrew, are off the roster, as is nil.
  @on_roster ["interested", "going"]

  @typedoc """
  The ports it runs with: those of `Bot.Discord.Application.DrawEventPost`,
  which it hands an event with no post recorded or cancelled since, with
  a server that also reads the Person's Discord account and their
  participation status (`Bot.Discord.Application.FollowServer`), and
  posts that also edit a first message's text alone
  (`c:Bot.Discord.Application.ForumPosts.edit_first_message_text/2`) and
  tell whether a user is a member of a post's thread
  (`c:Bot.Discord.Application.ForumPosts.member_of_post/2`); and
  `drawn`, which gets how each drawing of the post the follow runs ended,
  for the caller to log what only the log can say (duplicates left, a
  sweep stopped, a post gone), as it logs any drawing's.
  """
  @type ports :: %{
          server: module(),
          forums: module(),
          posts: module(),
          retry_delay: non_neg_integer(),
          deadline: integer(),
          attempt_time: non_neg_integer(),
          drawn: (DrawEventPost.outcome() -> term())
        }

  @typedoc """
  How a follow ended: the Person follows the post; or followed it
  already, a member of its thread, so nothing was edited; or follows it, but
  the mention was left on the status card of the post named, since
  Discord refused to edit it away, with why; the post recorded is gone
  from Discord (a moderator deleted it, or its status card), so nobody
  can follow it; or there was nothing to follow: the event is not one a
  reader acting for no Person sees (a draft, or gone), it is cancelled,
  it takes no more interest (it took place, is settling up or done), the
  Person is no longer on its roster, no Person has the PersonId, or the
  Person has no Discord account.
  """
  @type outcome ::
          :followed
          | :follows_already
          | {:mention_left, post_id :: String.t(), reason :: term()}
          | {:post_gone, post_id :: String.t()}
          | :not_published
          | :cancelled
          | {:cancelled_post_not_closed, post_id :: String.t(), failure()}
          | :no_longer_open
          | :not_on_roster
          | :no_person
          | :no_discord_account

  @typedoc """
  Why a follow failed: too little time was left before the deadline to
  start an attempt (`:no_time_to_follow`); the server names no post for
  the event once its post was drawn (`:post_not_recorded`); the step the
  server or Discord refused, and why; a failure that may pass with no
  time left to retry; or why the drawing of the post it handed over
  failed.
  """
  @type failure ::
          :no_time_to_follow
          | :post_not_recorded
          | {:read_event
             | :read_discord_account
             | :read_participation
             | :mention
             | :reopen_post, reason :: term()}
          | {:no_time_to_retry, failure()}
          | DrawEventPost.failure()

  @doc """
  Makes the Person `person_id` follow the post of the event `event_id`
  with `ports`.
  """
  @spec run(ports(), String.t(), String.t()) ::
          {:ok, outcome()} | {:error, failure()}
  def run(ports, event_id, person_id) do
    case follow_with_retry(ports, event_id, person_id) do
      :draw_post -> draw_then_follow(ports, event_id, person_id)
      result -> cancelled_since(result, ports, event_id)
    end
  end

  # Every handler for an event makes sure its post exists: an event with
  # no post recorded has its whole post drawn, which finds it or creates
  # it and records it, before the Person follows it. The drawing records
  # the post, so the follow after it finds it recorded.
  defp draw_then_follow(ports, event_id, person_id) do
    with {:ok, _drawn} <- draw(ports, event_id) do
      case follow_with_retry(ports, event_id, person_id) do
        # The server should name the post the drawing recorded.
        :draw_post -> {:error, :post_not_recorded}
        result -> cancelled_since(result, ports, event_id)
      end
    end
  end

  # The event read again once the edits were done says it was cancelled
  # since the follow first read it: its whole post is drawn, which closes
  # and locks it.
  defp cancelled_since({:cancelled_since, result, nothing}, ports, event_id) do
    with {:ok, _drawn} <- draw(ports, event_id), do: cancelled_result(result, nothing)
  end

  # A cancelled or done event's post found open, which this run did not
  # reopen: drawn, which closes and locks it, but a drawing that fails
  # does not hold the event back, since closing it is the EventCancelled
  # or EventArchived handler's job; it is reported.
  defp cancelled_since({:close_for_good, post_id, nothing}, ports, event_id) do
    case draw(ports, event_id) do
      {:ok, _drawn} -> {:ok, nothing}
      {:error, failure} -> {:ok, {:cancelled_post_not_closed, post_id, failure}}
    end
  end

  defp cancelled_since(result, _ports, _event_id), do: result

  # A follow that failed on an event cancelled since has nothing left to
  # follow, so it does not hold the event back.
  defp cancelled_result({:ok, _outcome} = followed, _nothing), do: followed
  defp cancelled_result({:error, _failure}, nothing), do: {:ok, nothing}

  # Draws the whole post, handing how the drawing ended to the ports'
  # `drawn`, for the caller to log what only the log can say.
  defp draw(%{drawn: drawn} = ports, event_id) do
    with {:ok, outcome} = drawn_post <- DrawEventPost.run(Map.delete(ports, :drawn), event_id) do
      drawn.(outcome)
      drawn_post
    end
  end

  # A failure that may pass runs the follow once more, whole: every step
  # is idempotent. A retry that finds the event cancelled since reads its
  # post, and closes and locks it again when the first attempt left it
  # reopened.
  defp follow_with_retry(ports, event_id, person_id) do
    Retry.once(ports, follow(ports, event_id, person_id), fn ->
      follow(ports, event_id, person_id)
    end)
  end

  # The stream kills the handler at the deadline, maybe between the
  # mention and its clearing: an attempt starts only with an attempt's
  # time left, as a drawing of the post does.
  defp follow(ports, event_id, person_id) do
    if Retry.time_left(ports) >= ports.attempt_time,
      do: follow_event(ports, event_id, person_id),
      else: {:error, :no_time_to_follow}
  end

  defp follow_event(%{server: server} = ports, event_id, person_id) do
    case server.get_event(event_id, nil) do
      {:ok, %Event{status: "cancelled"} = event} -> closed_for_good(ports, event, :cancelled)
      {:ok, %Event{status: "done"} = event} -> closed_for_good(ports, event, :no_longer_open)
      {:ok, %Event{status: status}} when status in @no_longer_open -> {:ok, :no_longer_open}
      {:ok, %Event{} = event} -> follow_as(ports, event, person_id)
      {:error, :not_found} -> {:ok, :not_published}
      {:error, reason} -> {:error, {:read_event, reason}}
    end
  end

  # Nothing is followed on a cancelled or done event, but its post must
  # stay closed and locked (`Event.post_closed_for_good?/1`): an earlier
  # follow may have reopened it and stopped before it could close it
  # again. A post found open has its whole post drawn, which closes and
  # locks it. `nothing` is the outcome that says why nothing is followed.
  defp closed_for_good(%{posts: posts}, event, nothing),
    do: ClosedForGoodPost.check(posts, event, nothing)

  defp follow_as(%{server: server} = ports, event, person_id) do
    case server.get_person_discord_account(person_id) do
      {:ok, nil} -> {:ok, :no_discord_account}
      {:ok, discord_user_id} -> follow_on_roster(ports, event, person_id, discord_user_id)
      {:error, :not_found} -> {:ok, :no_person}
      {:error, reason} -> {:error, {:read_discord_account, reason}}
    end
  end

  # Following the post is for the Person on the roster: one who left it
  # since declaring interest (a late replay, a retry of a frozen event
  # hours later) follows nothing.
  defp follow_on_roster(%{server: server} = ports, event, person_id, discord_user_id) do
    case server.get_personal_event_view(event.event_id, person_id) do
      {:ok, %PersonalEventView{participation_status: status}} when status in @on_roster ->
        mention(ports, event, discord_user_id)

      {:ok, %PersonalEventView{}} ->
        {:ok, :not_on_roster}

      {:error, reason} ->
        {:error, {:read_participation, reason}}
    end
  end

  defp mention(_ports, %Event{forum_post: %EventForumPost{post_id: nil}}, _discord_user_id),
    do: :draw_post

  defp mention(
         %{posts: posts} = ports,
         %Event{forum_post: %EventForumPost{post_id: post_id}} = event,
         discord_user_id
       ) do
    case posts.member_of_post(post_id, discord_user_id) do
      # Nothing is edited, so no post is reopened: no cancel since can
      # need its post closed again.
      {:ok, :member} -> {:ok, :follows_already}
      _not_member_or_unknown -> mention_and_clear(ports, event, post_id, discord_user_id)
    end
  end

  defp mention_and_clear(%{posts: posts} = ports, event, post_id, discord_user_id) do
    case mentioned(posts, post_id, Following.mention(discord_user_id)) do
      {:ok, _reopened?} ->
        followed =
          case posts.edit_first_message_text(post_id, Following.cleared()) do
            :ok -> {:ok, :followed}
            # The Person follows already, and the redraw of the card on the
            # RosterChanged recorded after InterestDeclared clears the text.
            {:error, reason} -> {:ok, {:mention_left, post_id, reason}}
          end

        read_again(ports, event, followed)

      # The post it reopened may be the one a cancel's run closed and
      # locked: whatever stopped the follow, the event is read again.
      {stopped, true = _reopened?} ->
        read_again(ports, event, stopped)

      {stopped, false = _reopened?} ->
        stopped
    end
  end

  # The follow may have read the event before it was cancelled, and the
  # post it reopened be the one the cancel's run had closed and locked, or
  # its edits of the open post have landed after the cancel's run drew it
  # and before that run closed it: the event is read again once the edits
  # are done, whatever the clearing answered.
  defp read_again(%{server: server}, %Event{event_id: event_id}, followed) do
    case server.get_event(event_id, nil) do
      {:ok, %Event{} = event} ->
        if Event.post_closed_for_good?(event),
          do: {:cancelled_since, followed, nothing_to_follow(event)},
          else: followed

      # Gone since: no post is left to close.
      {:error, :not_found} ->
        followed

      {:error, reason} ->
        {:error, {:read_event, reason}}
    end
  end

  # Why nothing is followed on an event whose post ends closed for good.
  defp nothing_to_follow(%Event{status: "cancelled"}), do: :cancelled
  defp nothing_to_follow(%Event{}), do: :no_longer_open

  # How the mention went, and whether the follow reopened the post.
  defp mentioned(posts, post_id, mention) do
    case posts.edit_first_message_text(post_id, mention) do
      # Discord closes a post that goes quiet, and refuses to edit a
      # message in it: reopened, its lock left as a moderator set it, then
      # edited once more.
      {:error, :post_closed} ->
        case posts.reopen_closed_post(post_id) do
          :ok -> {edited(post_id, posts.edit_first_message_text(post_id, mention)), true}
          # A moderator deleted it since the refused mention.
          {:error, :unknown_channel} -> {{:ok, {:post_gone, post_id}}, false}
          {:error, reason} -> {{:error, {:reopen_post, reason}}, false}
        end

      answer ->
        {edited(post_id, answer), false}
    end
  end

  defp edited(_post_id, :ok), do: :ok

  # A moderator deleted the post, or its status card, which can never be
  # edited again, and no other post can be recorded: nobody can follow it,
  # now or on a retry, so it is reported, not failed.
  defp edited(post_id, {:error, refusal}) when refusal in [:unknown_channel, :unknown_message],
    do: {:ok, {:post_gone, post_id}}

  defp edited(_post_id, {:error, reason}), do: {:error, {:mention, reason}}
end
