defmodule Bot.Discord.Application.NotifyWithdrawal do
  @moduledoc """
  Tells an event's organizers that a participant withdrew from it, by a
  notice posted in the event's forum post that mentions them (see
  `Bot.Discord.Domain.WithdrawalNotice`): notifications go by mentions in
  the event post first, direct messages being opt-in, and nobody having
  opted in, since notification preferences do not exist yet.

  The notice runs while it still makes sense: the domain event may be
  handled long after the click, by a replay or by the server's retry of a
  frozen event, hours later.

  1. It reads the event as a reader acting for no Person. One it does not
     see (a draft, or gone) has no post: nothing to tell. An event that
     took place or is settling up takes no more withdrawals, and its post
     was likely closed for quiet: nothing to tell. A cancelled event's
     post is closed and locked, as is a done one's, and reopening it to
     tell the organizers would be wrong: nothing to tell. Its recorded
     post is read all the same, one Discord request, since an earlier run
     may have reopened it to post its notice and stopped before it closed
     it again: found open, it has its whole post drawn by
     `Bot.Discord.Application.DrawEventPost`, which closes and locks it;
     found gone, nothing is left to close. A read refused, or a drawing
     that fails, does not fail the run, which reports it
     (`:cancelled_post_not_closed`): closing a cancelled or done event's
     post is the `EventCancelled` or `EventArchived` handler's job.
  2. It reads how the participant is named: their Discord account and
     display name. No Person has the PersonId (a merge of two Persons will
     leave one gone): nothing to tell.
  3. It reads the participant's own participation status, from their
     personal event view: one no longer Withdrawn came back since, by
     clicking Interested, and is no news to the organizers.
  4. It draws the notice. With no organizer left to mention (the only
     organizer withdrew, or none has a Discord account) nothing is posted
     nor read: a notice would notify nobody. An organizer with no Discord
     account is given back by PersonId, for the caller to log.
  5. An event with no post recorded has its whole post drawn by
     `DrawEventPost` first, as every handler for an event makes sure its
     post exists, then the notice runs again; an event that still names
     no post then fails it (`:post_not_recorded`).
  6. It looks in the post for the bot's notice of this domain event,
     among the messages posted since a minute before it (see
     `Bot.Discord.Domain.WithdrawalNotice.search_from/1`), a page of at
     most 100 at a time, paging forward from the newest of each full page
     until a shorter one: found, the notice was posted already, by an
     earlier delivery, a replay or a retry, and nothing is posted again.
     The marker deduplicates runs one after another, not runs at the same
     time: two bots of an overlapping deploy may both search before
     either posts, and both post (see 9). Each page is read only with an
     attempt's time left before the deadline (`{:search_out_of_time,
     pages_read}` otherwise, saying how many pages it read): a run the
     stream kills between its search and its post could post twice. So
     each run covers about the messages it can page through while an
     attempt's time is still left, some ten seconds: a post with more
     messages since the withdrawal than that, which only a long freeze on
     a very busy post gathers, ends every run out of time, and the Event
     stays frozen until a Janus admin dismisses the held domain event.
     Discord lists a post's messages as none, not refused, to a bot
     without Read Message History there, which the bot gives itself on
     the forum (see `Bot.Discord.Domain.ForumLock.bot_permissions/0`):
     without it every replay would post again.
  7. It posts the notice. A post Discord closed for quiet, or that a
     moderator locked, is not read first to find it closed: Discord
     refuses the message (`:post_closed`), and on that refusal the post is
     reopened, its lock left as a moderator set it, and the notice posted
     once more; a second refusal fails the run rather than reopen the post
     again. A post a moderator deleted, found by the search or the post,
     is reported, not failed: the reference is first writer wins, so no
     other post can be recorded, and nobody can read a notice in this one,
     now or on a retry.
  8. The run may have read the event before it was cancelled or archived:
     the post it reopened may be the one the cancel's run closed and
     locked, and its notice may have landed on the open post after that
     run drew it and before it closed it. So once the notice is posted,
     it reads the event again, and has the whole post of one cancelled or
     done since drawn by `DrawEventPost`, which closes and locks it, as
     `Bot.Discord.Application.FollowEventPost` does. Should that read or
     drawing fail, the run fails, and the retry of the frozen event finds
     the notice posted and the event cancelled, and closes the post as in
     1; a drawing that had too little time left fails it with
     `:no_time_to_close`, since that retry tells nobody again. This comes
     before the sweep (9), which never fails the run and so must not use
     up the time the closing needs.
  9. Once it posted the notice, or found one, it searches the post again,
     by the same rules, for every notice of the domain event the bot
     posted, and deletes all but the oldest (the lowest snowflake), so
     every run that ends leaves the same one notice: of two overlapping
     runs, the last to post sees both, since its search follows its own
     post, which follows the other's. Both may have notified the
     organizers once each before the sweep, and a mention's notification
     may outlive the deleted message. The sweep stops at the first
     message created more than the stream's handler timeout after the
     oldest notice it saw, by their snowflakes, both Discord's clock, so
     it reads no further page of a busy post: a duplicate exists only
     when two runs searched before either posted, and each run posts
     within its handler timeout of its start, so the later run's notice
     follows the earlier one's by less than the handler timeout, while a
     run that starts later finds the notice and posts none. A duplicate
     another run deleted first counts as deleted. Each page is read, and
     each duplicate deleted, only with an attempt's time left, as in the
     search: a delete Nostrum holds for a rate limit could otherwise run
     past the deadline. A delete Discord refuses, a duplicate left for
     want of time (`:no_time_to_delete`), or a sweep Discord refuses to
     list for or that runs out of time, does not fail the run: the notice
     is posted, and failing would freeze the Event for a retry that posts
     nothing new. It goes to the ports' `swept`, for the caller to log,
     naming the post and the message, with whether this run posted the
     notice or found it posted already: a run that posted none cannot
     have posted a duplicate.

  Any read the server or Discord refuses, and a post or reopen Discord
  refuses, fail the run with the step and why, which a retry may get
  past. Each attempt starts only with an attempt's time left before the
  deadline (`:no_time_to_notify` otherwise). An attempt stopped by a
  failure that may pass is run again once, whole, the retry started only
  with an attempt's time left (see `Bot.Discord.Application.Retry`):
  every step is idempotent. A drawing it hands over keeps its own rules,
  and its failure is the run's, but for the closing of a cancelled event's
  post the run did not reopen (see 1); how each drawing ended goes to the
  ports' `drawn`, for the caller to log what only the log can say.
  """

  alias Bot.Discord.Application.ClosedForGoodPost
  alias Bot.Discord.Application.DrawEventPost
  alias Bot.Discord.Application.Retry
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventForumPost
  alias Bot.Discord.Domain.PersonalEventView
  alias Bot.Discord.Domain.WithdrawalNotice

  # The statuses past the point where the event takes a withdrawal: its
  # roster is what it was, and its post was likely closed for quiet.
  @no_longer_open ["took_place", "settling_up"]

  # A page holds at most this many messages, the most Discord gives: a
  # shorter page is the last.
  @page_size 100

  @typedoc """
  The ports it runs with: those of `Bot.Discord.Application.DrawEventPost`,
  which it hands an event with no post recorded, or cancelled or done
  since, with a server that also reads how the participant is named and
  their participation status
  (`Bot.Discord.Application.WithdrawalNoticeServer`); `messages`, which
  reads and posts the post's messages
  (`Bot.Discord.Application.PostMessages`); `handler_timeout`, the
  stream's timeout for a handler, in milliseconds, which bounds how long
  after the oldest notice a duplicate can be created; `drawn`, which
  gets how each drawing of the post it runs ended, for the caller to
  log; `swept`, which gets how the sweep for duplicates of the notice
  ended, for the caller to log; and, for a test, `clock` (see
  `Bot.Discord.Application.Retry`).
  """
  @type ports :: %{
          required(:server) => module(),
          required(:forums) => module(),
          required(:posts) => module(),
          required(:messages) => module(),
          required(:retry_delay) => non_neg_integer(),
          required(:deadline) => integer(),
          required(:attempt_time) => non_neg_integer(),
          required(:handler_timeout) => non_neg_integer(),
          required(:drawn) => (DrawEventPost.outcome() -> term()),
          required(:swept) => (sweep() -> term()),
          optional(:clock) => (-> integer())
        }

  @typedoc """
  How the sweep for duplicates of the notice ended: nothing left but the
  oldest notice; in the post, duplicates left, each with why: Discord
  refused to delete it, or too little time was left before the deadline
  to try (`:no_time_to_delete`); or the sweep stopped in the post,
  whether this run posted the notice or found it posted already, Discord
  refusing to list its messages or too little time left to read the next
  page, with how many pages it read. What it left stays until a
  moderator deletes it.
  """
  @type sweep ::
          :swept
          | {:duplicates_left, post_id :: String.t(),
             [{message_id :: String.t(), reason :: :no_time_to_delete | term()}]}
          | {:sweep_stopped, post_id :: String.t(), :posted | :already_posted,
             {:read_messages, reason :: term()}
             | {:search_out_of_time, pages_read :: non_neg_integer()}}

  @typedoc """
  How a run ended: the notice is posted, or was posted already for this
  domain event, each with the PersonIds of the organizers it could not
  mention, having no Discord account; no organizer is left to mention,
  with those PersonIds; the post recorded is gone from Discord (a
  moderator deleted it), so nobody can read a notice in it; or there was
  nothing to tell: the event is not one a reader acting for no Person
  sees (a draft, or gone), it is cancelled, it no longer takes a
  withdrawal (it took place, is settling up or done), no Person has the
  PersonId, or the participant is no longer Withdrawn; or a cancelled or
  done event's post may be left open, which this run did not reopen.
  """
  @type outcome ::
          {:posted, [String.t()]}
          | {:already_posted, [String.t()]}
          | {:nobody_to_mention, [String.t()]}
          | {:post_gone, post_id :: String.t()}
          | :not_published
          | :cancelled
          | :no_longer_open
          | :no_person
          | :not_withdrawn
          | {:cancelled_post_not_closed, post_id :: String.t(), failure()}

  @typedoc """
  Why a run failed: too little time was left before the deadline to
  start an attempt (`:no_time_to_notify`), or to read the next page of
  the post's messages, with how many pages the search read
  (`{:search_out_of_time, pages_read}`), or for the drawing of the
  post it handed over (`:out_of_time`), or, the notice posted, for the
  drawing that closes the post of an event cancelled or done since
  (`:no_time_to_close`); the server names no post for the
  event once its post was drawn (`:post_not_recorded`); the step the
  server or Discord refused, and why; a failure that may pass with no
  time left to retry; or why the drawing of the post it handed over
  failed.
  """
  @type failure ::
          :no_time_to_notify
          | {:search_out_of_time, pages_read :: non_neg_integer()}
          | :out_of_time
          | :no_time_to_close
          | :post_not_recorded
          | {:read_event
             | :read_person
             | :read_participation
             | :bot_user
             | :read_messages
             | :post_notice
             | :reopen_post, reason :: term()}
          | {:no_time_to_retry, failure()}
          | DrawEventPost.failure()

  @doc """
  Tells the organizers of the event `event_id` that the Person
  `person_id` withdrew, for the domain event `envelope_id`, with `ports`.
  """
  @spec run(ports(), String.t(), String.t(), String.t()) :: {:ok, outcome()} | {:error, failure()}
  def run(ports, envelope_id, event_id, person_id) do
    case attempt_with_retry(ports, envelope_id, event_id, person_id) do
      :draw_post -> draw_then_notify(ports, envelope_id, event_id, person_id)
      result -> closed_since(result, ports, event_id)
    end
  end

  # A cancelled or done event's post found open, which an earlier run
  # reopened to post its notice and could not close again: drawn, which
  # closes and locks it.
  defp closed_since({:close_for_good, post_id, nothing}, ports, event_id) do
    case draw(ports, event_id) do
      {:ok, _drawn} -> {:ok, nothing}
      {:error, failure} -> {:ok, {:cancelled_post_not_closed, post_id, failure}}
    end
  end

  defp closed_since(result, _ports, _event_id), do: result

  # Every handler for an event makes sure its post exists: an event with
  # no post recorded has its whole post drawn, which finds it or creates
  # it and records it, before the notice is posted in it.
  defp draw_then_notify(ports, envelope_id, event_id, person_id) do
    with {:ok, _drawn} <- draw(ports, event_id) do
      case attempt_with_retry(ports, envelope_id, event_id, person_id) do
        # The server should name the post the drawing recorded.
        :draw_post -> {:error, :post_not_recorded}
        result -> closed_since(result, ports, event_id)
      end
    end
  end

  # Draws the whole post, handing how the drawing ended to the ports'
  # `drawn`, for the caller to log what only the log can say.
  defp draw(%{drawn: drawn} = ports, event_id) do
    with {:ok, outcome} = drawn_post <-
           DrawEventPost.run(
             Map.drop(ports, [:drawn, :messages, :swept, :handler_timeout]),
             event_id
           ) do
      drawn.(outcome)
      drawn_post
    end
  end

  # A failure that may pass runs the whole attempt once more: every step
  # is idempotent.
  defp attempt_with_retry(ports, envelope_id, event_id, person_id) do
    Retry.once(ports, attempt(ports, envelope_id, event_id, person_id), fn ->
      attempt(ports, envelope_id, event_id, person_id)
    end)
  end

  # The stream kills the handler at the deadline, maybe between the
  # search for the notice and its posting: an attempt starts only with an
  # attempt's time left, as a drawing of the post does.
  defp attempt(ports, envelope_id, event_id, person_id) do
    if Retry.time_left(ports) >= ports.attempt_time,
      do: notify_event(ports, envelope_id, event_id, person_id),
      else: {:error, :no_time_to_notify}
  end

  defp notify_event(%{server: server} = ports, envelope_id, event_id, person_id) do
    case server.get_event(event_id, nil) do
      {:ok, %Event{status: "cancelled"} = event} -> closed_for_good(ports, event, :cancelled)
      {:ok, %Event{status: "done"} = event} -> closed_for_good(ports, event, :no_longer_open)
      {:ok, %Event{status: status}} when status in @no_longer_open -> {:ok, :no_longer_open}
      {:ok, %Event{} = event} -> name_participant(ports, envelope_id, event, person_id)
      {:error, :not_found} -> {:ok, :not_published}
      {:error, reason} -> {:error, {:read_event, reason}}
    end
  end

  # Nothing is posted on a cancelled or done event, whose post must stay
  # closed and locked (`Event.post_closed_for_good?/1`). `nothing` is the
  # outcome that says why.
  defp closed_for_good(%{posts: posts}, event, nothing),
    do: ClosedForGoodPost.check(posts, event, nothing)

  defp name_participant(%{server: server} = ports, envelope_id, event, person_id) do
    case server.get_person_discord_account_and_name(person_id) do
      {:ok, naming} -> still_withdrawn(ports, envelope_id, event, person_id, naming)
      {:error, :not_found} -> {:ok, :no_person}
      {:error, reason} -> {:error, {:read_person, reason}}
    end
  end

  # A participant who came back since, by clicking Interested, is no news
  # to the organizers.
  defp still_withdrawn(%{server: server} = ports, envelope_id, event, person_id, naming) do
    case server.get_personal_event_view(event.event_id, person_id) do
      {:ok, %PersonalEventView{participation_status: "withdrawn"}} ->
        notify(ports, envelope_id, event, person_id, naming)

      {:ok, %PersonalEventView{}} ->
        {:ok, :not_withdrawn}

      {:error, :not_found} ->
        {:ok, :not_published}

      {:error, reason} ->
        {:error, {:read_participation, reason}}
    end
  end

  defp notify(ports, envelope_id, event, person_id, naming) do
    case WithdrawalNotice.notice(event.organizers, person_id, naming, envelope_id) do
      {:ok, notice, unmentionable} -> post(ports, envelope_id, event, notice, unmentionable)
      {:nobody_to_mention, unmentionable} -> {:ok, {:nobody_to_mention, unmentionable}}
    end
  end

  defp post(
         _ports,
         _envelope_id,
         %Event{forum_post: %EventForumPost{post_id: nil}},
         _notice,
         _ids
       ),
       do: :draw_post

  defp post(
         %{forums: forums} = ports,
         envelope_id,
         %Event{forum_post: %EventForumPost{post_id: post_id}} = event,
         notice,
         unmentionable
       ) do
    # The closing of a post cancelled since can fail the run, while the
    # sweep never does: the closing runs first, so the sweep cannot use up
    # its time.
    with {:ok, bot_user_id} <- bot_user(forums),
         {:ok, {told, _unmentionable}} = result when told in [:posted, :already_posted] <-
           post_once(ports, post_id, bot_user_id, envelope_id, {notice, unmentionable}),
         {:ok, _outcome} = ended <- told_since(told, ports, event, result) do
      sweep(ports, post_id, bot_user_id, envelope_id, told)
      ended
    end
  end

  # Only a run that posted may have reopened the post.
  defp told_since(:posted, ports, event, posted), do: read_again(ports, event, posted)
  defp told_since(:already_posted, _ports, _event, already_posted), do: already_posted

  # Two bots of an overlapping deploy may both search before either
  # posts, and both post. Once posted, the post is searched again for
  # every notice of the domain event, up to the first message created
  # more than the handler timeout after the oldest notice seen (no
  # duplicate comes later), and all but the oldest, the lowest snowflake,
  # are deleted, so every run that ends leaves the same one. The notice
  # is posted whatever the sweep meets: a duplicate Discord refuses to
  # delete or left for want of time, and a sweep Discord refuses to list
  # for or that runs out of time, are handed to the ports' `swept`, for
  # the caller to log, rather than fail the run, which would freeze the
  # Event for a retry that posts nothing new.
  # `told` says whether this run posted the notice or found it posted
  # already: a run that posted none cannot have posted a duplicate.
  defp sweep(%{swept: swept} = ports, post_id, bot_user_id, envelope_id, told) do
    search_from = WithdrawalNotice.search_from(envelope_id)

    case notices(ports, post_id, bot_user_id, envelope_id, search_from, {[], 0}) do
      {:ok, found} ->
        left =
          for notice <- duplicates(found, ports.handler_timeout),
              {:error, reason} <- [delete(ports, post_id, notice.id)],
              # Another run's sweep deleted it first.
              reason != :unknown_message,
              do: {notice.id, reason}

        swept.(swept(post_id, left))

      {:out_of_time, pages_read} ->
        swept.({:sweep_stopped, post_id, told, {:search_out_of_time, pages_read}})

      {:error, refusal} ->
        swept.({:sweep_stopped, post_id, told, {:read_messages, refusal}})
    end
  end

  # A delete Nostrum holds for a rate limit could run past the deadline,
  # where the stream kills the run: each duplicate is deleted only with an
  # attempt's time left, and left otherwise, for the caller to warn of.
  defp delete(%{messages: messages} = ports, post_id, message_id) do
    if Retry.time_left(ports) >= ports.attempt_time,
      do: messages.delete_message(post_id, message_id),
      else: {:error, :no_time_to_delete}
  end

  defp swept(_post_id, []), do: :swept
  defp swept(post_id, left), do: {:duplicates_left, post_id, left}

  # Every notice but the oldest, among those created within the handler
  # timeout of it. Snowflakes are compared as numbers: a newer one may be
  # longer.
  defp duplicates(notices, handler_timeout) do
    case Enum.sort_by(notices, &String.to_integer(&1.id)) do
      [] ->
        []

      [oldest | newer] ->
        Enum.reject(newer, &WithdrawalNotice.created_later?(&1.id, oldest.id, handler_timeout))
    end
  end

  # The oldest notice among `notices`, nil for none.
  defp oldest([]), do: nil
  defp oldest(notices), do: Enum.min_by(notices, &String.to_integer(&1.id))

  # Whether the page holds a message created more than the handler
  # timeout after the oldest notice seen: no duplicate of it comes later.
  defp past_duplicates?(_page, nil, _handler_timeout), do: false

  defp past_duplicates?(page, oldest, handler_timeout),
    do: Enum.any?(page, &WithdrawalNotice.created_later?(&1.id, oldest.id, handler_timeout))

  # The run may have read the event before it was cancelled or archived:
  # the post it reopened may be the one the cancel's run closed and
  # locked, and its notice may have landed on the open post after that run
  # drew it and before it closed it. So once the notice is posted, the
  # event is read again, and the whole post of one cancelled or done since
  # is drawn, which closes and locks it.
  defp read_again(%{server: server} = ports, %Event{event_id: event_id}, posted) do
    case server.get_event(event_id, nil) do
      {:ok, %Event{} = event} ->
        closed_again(ports, event, posted)

      # Gone since: no post is left to close.
      {:error, :not_found} ->
        posted

      {:error, reason} ->
        {:error, {:read_event, reason}}
    end
  end

  # The notice is posted: a drawing out of time fails with a reason of
  # its own, since the retry only closes the post, telling nobody again.
  defp closed_again(ports, %Event{event_id: event_id} = event, posted) do
    if Event.post_closed_for_good?(event),
      do: closed_again(draw(ports, event_id), posted),
      else: posted
  end

  defp closed_again({:ok, _drawn}, posted), do: posted
  defp closed_again({:error, :out_of_time}, _posted), do: {:error, :no_time_to_close}
  defp closed_again({:error, _failure} = failed, _posted), do: failed

  defp bot_user(forums) do
    case forums.bot_user_id() do
      {:ok, bot_user_id} -> {:ok, bot_user_id}
      {:error, reason} -> {:error, {:bot_user, reason}}
    end
  end

  # The notice is posted only when the post holds none of this domain
  # event yet: a replay or the retry of a frozen Event finds the one
  # posted. Two bots of an overlapping deploy may both post; the sweep
  # that follows leaves one.
  defp post_once(ports, post_id, bot_user_id, envelope_id, drawn) do
    {notice, unmentionable} = drawn
    search_from = WithdrawalNotice.search_from(envelope_id)

    case posted?(ports, post_id, bot_user_id, envelope_id, search_from, 0) do
      {:ok, true} -> {:ok, {:already_posted, unmentionable}}
      {:ok, false} -> posted(create(ports, post_id, notice), post_id, unmentionable)
      {:out_of_time, pages_read} -> {:error, {:search_out_of_time, pages_read}}
      {:error, refusal} -> refused(:read_messages, refusal, post_id)
    end
  end

  # Discord refuses a message in a post it closed for quiet (50083):
  # reopened, its lock left as a moderator set it, then posted once more.
  # A second refusal fails the run rather than reopen it again.
  defp create(%{messages: messages, posts: posts}, post_id, notice) do
    case messages.create_message(post_id, notice) do
      {:error, :post_closed} ->
        case posts.reopen_closed_post(post_id) do
          :ok -> messages.create_message(post_id, notice)
          {:error, :unknown_channel} -> {:error, :unknown_channel}
          {:error, reason} -> {:error, {:reopen_post, reason}}
        end

      answer ->
        answer
    end
  end

  defp posted(:ok, _post_id, unmentionable), do: {:ok, {:posted, unmentionable}}

  defp posted({:error, refusal}, post_id, _unmentionable),
    do: refused(:post_notice, refusal, post_id)

  # A moderator deleted the post: the reference is first writer wins, so
  # no other post can be recorded, and nobody can read a notice in this
  # one, now or on a retry. Reported, not failed. Any other refusal fails
  # the step, which a retry may get past.
  defp refused(_step, :unknown_channel, post_id), do: {:ok, {:post_gone, post_id}}
  defp refused(_step, {:reopen_post, reason}, _post_id), do: {:error, {:reopen_post, reason}}
  defp refused(step, refusal, _post_id), do: {:error, {step, refusal}}

  # Whether the post holds the bot's notice of the domain event among the
  # messages after `after_id`, paging forward from the newest of each full
  # page.
  # Each page is read only with an attempt's time left, so a run slowed
  # while it looks for the notice posts none, as a drawing of the post
  # creates none: the stream would kill it before the post, or between
  # the post and the end of the run. Out of time, it says how many pages
  # it read, `pages_read` so far.
  defp posted?(
         %{messages: messages} = ports,
         post_id,
         bot_user_id,
         envelope_id,
         after_id,
         pages_read
       ) do
    with :ok <- time_for_a_page(ports, pages_read),
         {:ok, page} <- messages.list_messages_after(post_id, after_id) do
      cond do
        Enum.any?(page, &WithdrawalNotice.posted?(&1, bot_user_id, envelope_id)) ->
          {:ok, true}

        length(page) < @page_size ->
          {:ok, false}

        true ->
          posted?(ports, post_id, bot_user_id, envelope_id, List.last(page).id, pages_read + 1)
      end
    end
  end

  # Every notice of the domain event the bot posted among the messages
  # after `after_id`, paging forward to the last page, or to the page that
  # holds a message created more than the handler timeout after the
  # oldest notice seen, each page read only with an attempt's time left,
  # as in the search, `read` holding the notices found and the number of
  # pages read so far.
  defp notices(%{messages: messages} = ports, post_id, bot_user_id, envelope_id, after_id, read) do
    {found, pages_read} = read

    with :ok <- time_for_a_page(ports, pages_read),
         {:ok, page} <- messages.list_messages_after(post_id, after_id) do
      found = found ++ Enum.filter(page, &WithdrawalNotice.posted?(&1, bot_user_id, envelope_id))

      if length(page) < @page_size or past_duplicates?(page, oldest(found), ports.handler_timeout),
        do: {:ok, found},
        else:
          notices(
            ports,
            post_id,
            bot_user_id,
            envelope_id,
            List.last(page).id,
            {found, pages_read + 1}
          )
    end
  end

  defp time_for_a_page(ports, pages_read) do
    if Retry.time_left(ports) >= ports.attempt_time,
      do: :ok,
      else: {:out_of_time, pages_read}
  end
end
