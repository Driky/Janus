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
     stream), so the request is a one-time effect, posted by
     `Bot.Discord.Application.MentionInPost`, split over as many messages
     as Discord's 2000 characters need, each a whole request:
     `{:asked, count}`, how many it asked. A run that resumes a stopped one
     asks only those that one did not (`{:asked_past_cut, count}` when it
     could not tell); a run that finds everyone asked, or the request
     completed, asks nobody (`:asked_already`); one that finds it held by
     another run fails (`{:claim_request, :held}`), which freezes the
     Event until the server's retry; and a post a moderator deleted
     meanwhile asks nobody, failing nothing. Once the request is posted, it
     closes and locks again the post of an event cancelled or done
     meanwhile.

  A step the server or Discord refuses fails the run with the step and why;
  one that may pass runs steps 2 to 4 once more, whole, after
  `retry_delay` (`Bot.Discord.Application.Retry`): its claim, by the same
  claimant, is resumed, and the lookup makes that retry post only what the
  first attempt did not. A run killed between two messages leaves part of
  the request posted, claimed and not completed: the Event's retry, once
  the lease is over, resumes it, its lookup finding that part, and posts
  the rest. How each drawing ended goes to
  the ports' `drawn`, for the caller to log what only the log can say.
  """

  alias Bot.Discord.Application.DrawEventPost
  alias Bot.Discord.Application.MentionInPost
  alias Bot.Discord.Application.Retry
  alias Bot.Discord.Domain.ConfirmRequest
  alias Bot.Discord.Domain.Event

  # The confirm request of a domain event, as one of the bot's one-time
  # effects. Its name is the one the server records it under.
  @effect %{
    name: "confirm_request",
    claim_step: :claim_request,
    complete_step: :complete_request,
    done_already: :asked_already
  }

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
  `EventScheduled`, or moved by an `EventRescheduled`), the event, and
  the Event version the domain event produced, which the event's
  `schedule_event_version` names while that domain event set its date.
  """
  @type request :: %{
          why: ConfirmRequest.why(),
          event_id: String.t(),
          event_version: pos_integer()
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
    case DrawEventPost.run_reporting(ports, request.event_id) do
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
    reply = %{
      kind: @effect,
      post_step: :post_request,
      event: event,
      user_ids: user_ids,
      marker: ConfirmRequest.marker(request.event_version),
      messages:
        &ConfirmRequest.messages(
          request.why,
          event.event_id,
          event.schedule,
          request.event_version,
          &1
        )
    }

    case MentionInPost.run(ports, reply, request) do
      {:ok, {:mentioned, count}} -> {:ok, {:asked, count}}
      {:ok, {:mentioned_past_cut, count}} -> {:ok, {:asked_past_cut, count}}
      other -> other
    end
  end
end
