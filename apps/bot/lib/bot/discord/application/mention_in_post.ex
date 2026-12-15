defmodule Bot.Discord.Application.MentionInPost do
  @moduledoc """
  Posts a reply that mentions people in the event post
  (`Bot.Discord.Domain.MentionReply`) as a one-time effect, for the use
  cases that decide whom it mentions and what it says
  (`Bot.Discord.Application.AskToConfirm`,
  `Bot.Discord.Application.BumpDatePoll`).

  1. It claims the reply on the server
     (`Bot.Discord.Application.OneTimeEffect`). One never claimed before is
     posted whole, reading no message of the post. One a stopped run
     claimed may be posted in part, so the run looks in the post for the
     bot's own messages carrying the reply's marker
     (`Bot.Discord.Application.StoppedRunMessages`) and mentions only those
     they do not mention. Past the bound of that lookup, in practice never
     met, the run cannot tell whom it mentioned, and mentions everyone it
     did not find (`:mentioned_past_cut`): a mention twice is better than a
     reply lost for good. A message a moderator deleted is not found, and
     those it mentioned are mentioned again.
  2. It posts the reply's messages one after another. Discord refuses a
     message in a post closed for quiet: the post is reopened, its lock left
     as a moderator set it, and the message posted once more, a second
     refusal failing the run. A post a moderator deleted, met by the lookup
     or the posting, has nobody to mention in it (`{:post_gone, post_id}`),
     failing nothing.
  3. Once the last message is posted, or the lookup found everyone
     mentioned, it completes the reply, so no later run posts any of it.
  4. A cancel or an archiving may have closed and locked the post after the
     caller read the event, and the posting or the reopening may have opened
     it again: the event is read again once the reply is posted and
     completed, whatever the posting answered, and the whole post of one
     cancelled or done since is drawn, which closes and locks it. A read
     that fails for good, or again after the one retry of a failure that may
     pass, keeps the run's outcome: only the check is missing, which goes to
     the ports' `not_read_again`, for the caller to warn. After a posting
     that failed, the event is read once and not retried, its caller's own
     retry reading it anew, so that the read's retry cannot spend the time
     that one needs.
  """

  alias Bot.Discord.Application.DrawEventPost
  alias Bot.Discord.Application.OneTimeEffect
  alias Bot.Discord.Application.Retry
  alias Bot.Discord.Application.StoppedRunMessages
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.MentionReply

  @typedoc """
  The ports it runs with: those of `Bot.Discord.Application.DrawEventPost`,
  with a server that also claims and completes one-time effects, and posts
  that also post a reply and read a post's messages
  (`c:Bot.Discord.Application.ForumPosts.post_message/2`,
  `c:Bot.Discord.Application.ForumPosts.read_messages_after/2`);
  `claimant`, the name this run claims the reply under, its own, and
  `claim_lease`, how long a claim holds it, in milliseconds; `drawn`,
  which gets how each drawing of the post ended; and `not_read_again`,
  which gets why the event could not be read again once the reply was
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
  The reply: what kind of one-time effect it is, and the step a run's
  failure names when Discord refuses a message of it (`post_step`); the
  event, its post recorded; the Discord user IDs it mentions; its marker;
  and `messages`, its messages mentioning the Discord users given.
  """
  @type reply :: %{
          kind: OneTimeEffect.kind(),
          post_step: atom(),
          event: Event.t(),
          user_ids: [String.t(), ...],
          marker: String.t(),
          messages: ([String.t(), ...] -> [MentionReply.message(), ...])
        }

  @typedoc """
  How a run ended with nothing failed: how many it mentioned; that it found
  the reply posted or completed already, by the kind's `done_already`; or
  that the post is gone (see the steps above).
  """
  @type outcome ::
          {:mentioned | :mentioned_past_cut, pos_integer()}
          | {:post_gone, post_id :: String.t()}
          | (done_already :: atom())

  @typedoc """
  Why a run failed: the step the server or Discord refused, and why, the
  steps of claiming, completing and posting named by the reply; or the
  failure of the drawing of a post cancelled or done meanwhile.
  """
  @type failure :: DrawEventPost.failure()

  @doc "Posts `reply`, for the domain event of `request`, with `ports`."
  @spec run(ports(), reply(), OneTimeEffect.request()) :: {:ok, outcome()} | {:error, failure()}
  def run(ports, %{kind: kind} = reply, request) do
    OneTimeEffect.claimed(ports, kind, request, fn
      # No run claimed it before: none can have posted any of it.
      :first ->
        post(ports, reply, request, reply.user_ids, :mentioned)

      # A run claimed it and never completed it: it may have posted part.
      {:resumed, first_claimed_at} ->
        post_missing(ports, reply, request, first_claimed_at)
    end)
  end

  defp post_missing(ports, reply, request, first_claimed_at) do
    post_id = reply.event.forum_post.post_id

    case StoppedRunMessages.since(
           first_claimed_at,
           &ports.posts.read_messages_after(post_id, &1)
         ) do
      {:ok, posted} -> post_not_mentioned(ports, reply, request, posted, :mentioned)
      # Past its bound the lookup cannot tell whom the reply mentioned: it
      # mentions everyone not found, a mention twice being better than a
      # reply lost for good.
      {:cut, read} -> post_not_mentioned(ports, reply, request, read, :mentioned_past_cut)
      # A moderator deleted the post: nobody can be mentioned in it, now or
      # on a retry.
      {:error, :unknown_channel} -> {:ok, {:post_gone, post_id}}
      {:error, reason} -> {:error, {:read_messages, reason}}
    end
  end

  defp post_not_mentioned(ports, %{kind: kind} = reply, request, posted, mentioned_as) do
    mentioned = MentionReply.mentioned(posted, reply.marker)

    case Enum.reject(reply.user_ids, &MapSet.member?(mentioned, &1)) do
      [] -> OneTimeEffect.completed(ports, kind, request, kind.done_already)
      missing -> post(ports, reply, request, missing, mentioned_as)
    end
  end

  defp post(ports, reply, request, user_ids, mentioned_as) do
    posted =
      case post_each(ports, reply, reply.messages.(user_ids)) do
        :ok ->
          OneTimeEffect.completed(
            ports,
            reply.kind,
            request,
            {mentioned_as, length(user_ids)}
          )

        # A moderator deleted the post: nobody can be mentioned in it, now
        # or on a retry.
        {:error, {_step, :unknown_channel}} ->
          {:ok, {:post_gone, reply.event.forum_post.post_id}}

        {:error, _failure} = failed ->
          failed
      end

    read_again(ports, reply.event, posted)
  end

  # A cancel or an archiving may have closed and locked the post after
  # this run read the event, and this run's posting, or its reopening of
  # the post, may have opened it again: the event is read again once the
  # reply is posted, with one retry of a failure that may pass, and the
  # whole post of one cancelled or done since is drawn, which closes and
  # locks it.
  defp read_again(ports, event, {:ok, _outcome} = posted) do
    case Retry.once(ports, read_event(ports, event), fn -> read_event(ports, event) end) do
      {:ok, %Event{} = current} ->
        if Event.post_closed_for_good?(current),
          do: drawn_again(ports, event, posted),
          else: posted

      # Whatever the posting did stays done, the reply completed when it
      # was posted whole: only whether a cancel meanwhile needs the post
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
    with {:ok, _outcome} <- DrawEventPost.run_reporting(ports, event.event_id), do: posted
  end

  defp post_each(_ports, _reply, []), do: :ok

  defp post_each(ports, %{post_step: post_step} = reply, [message | more] = messages) do
    post_id = reply.event.forum_post.post_id

    case ports.posts.post_message(post_id, message) do
      :ok ->
        post_each(ports, reply, more)

      # Discord closes a post that goes quiet, and refuses a message in it:
      # reopened, its lock left as a moderator set it, then posted in once
      # more; refused again, the run fails rather than reopen it again.
      {:error, :post_closed} ->
        case ports.posts.reopen_closed_post(post_id) do
          :ok -> post_after_reopen(ports, reply, messages)
          {:error, reason} -> {:error, {:reopen_post, reason}}
        end

      {:error, reason} ->
        {:error, {post_step, reason}}
    end
  end

  defp post_after_reopen(ports, %{post_step: post_step} = reply, [message | more]) do
    case ports.posts.post_message(reply.event.forum_post.post_id, message) do
      :ok -> post_each(ports, reply, more)
      {:error, reason} -> {:error, {post_step, reason}}
    end
  end
end
