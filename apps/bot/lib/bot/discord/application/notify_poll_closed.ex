defmodule Bot.Discord.Application.NotifyPollClosed do
  @moduledoc """
  Tells the organizers of an event that its date poll closed at its
  deadline with no date chosen, once its `DatePollClosed` reaches the bot:
  each organizer with a Discord account gets the poll-closed notice
  (`Bot.Discord.Domain.PollClosedNotice`), a direct message, whether or not
  they opted in to others. Nothing is posted in the event post. A web-only
  Person is not told here: email reaches them once it exists.

  1. It draws the whole post first (`Bot.Discord.Application.DrawEventPost`),
     whose status card says the poll is closed. A drawing that fails fails
     the run, but only once the organizers are told: a cause that lasts,
     such as the forum's Picking a date tag deleted, fails every retry, and
     they have a date to pick meanwhile. The failure
     (`{:not_drawn, why, notice}`) says how telling them went. The claim
     below keeps the retries, which draw again, from telling them twice. A
     post a moderator deleted is no reason to keep the notice from them
     either.
  2. The domain event may be handled long after the poll closed (a replay,
     the retry of a frozen Event, a bot down or lagging), so it reads the
     event again as it is now: one that no longer picks a date
     (`{:not_picking_a_date, status}`), whose poll another one replaced
     (`:poll_replaced`) or that the server no longer shows (`:event_gone`)
     leaves nobody a date to pick from this poll, and tells nobody. One with
     no post recorded, which only a drawing that failed leaves, has nothing
     for the notice to link to: the run fails (`:no_post_recorded`), and the
     retry that records the post tells them.
  3. No organizer gets the notice twice, whatever handles the domain event
     again: the notice, to every organizer, is one one-time effect of the
     bot's consumer, named by the domain event's Event and Event version,
     which the run claims on the server before it sends any
     (`c:Bot.Discord.Application.PollClosedNoticeServer.claim_one_time_effect/3`):
     - `:first`: no run claimed it, so none sent any: the run tells every
       organizer, reading no direct message.
     - `:resumed`: a run claimed it and never completed it, so it may have
       told some: the run looks in each organizer's direct message channel
       for the bot's notice of this domain event
       (`Bot.Discord.Application.StoppedRunMessages`) and tells only those
       it finds none for. A lookup cut at its bound, in practice never,
       cannot tell, and the notice is sent: twice is better than lost.
     - `:held`: another run may be sending it now: the run sends nothing
       and fails (`{:claim_notice, :held}`), which freezes the Event; the
       server's retry comes after the claim's lease, and finds the notice
       completed or resumes it.
     - `:completed`: a run told everyone: nobody is told (`:told_already`).
  4. It tells the organizers one after another, and one it cannot tell
     keeps nobody else from the notice. One Discord refuses it for, such as
     one who blocks direct messages, is left untold, for the caller to log:
     no retry gets past that. One it failed for otherwise is told by a
     retry: the notice is not completed, and the run fails once it tried
     the others. Otherwise the notice is completed, so no later run sends any
     of it.

  A step the server or Discord fails at fails the run with the step and why;
  one that may pass runs steps 2 to 4 once more, whole, after `retry_delay`
  (`Bot.Discord.Application.Retry`): its claim, by the same claimant, is
  resumed, so that retry tells only whom the first attempt did not.
  """

  alias Bot.Discord.Application.DrawEventPost
  alias Bot.Discord.Application.Retry
  alias Bot.Discord.Application.StoppedRunMessages
  alias Bot.Discord.Domain.DatePoll
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventForumPost
  alias Bot.Discord.Domain.PollClosedNotice

  # The name the server records the notice of a domain event under, as one
  # of the bot's one-time effects.
  @effect "poll_closed_notice"

  @typedoc """
  The ports it runs with: those of `Bot.Discord.Application.DrawEventPost`,
  with a server that also claims and completes the notice
  (`Bot.Discord.Application.PollClosedNoticeServer`); `direct_messages`,
  which sends it (`Bot.Discord.Application.DirectMessages`); `claimant`,
  the name this run claims the notice under, its own, and `claim_lease`,
  how long a claim holds it, in milliseconds; and `drawn`, which gets how
  the drawing of the post ended.
  """
  @type ports :: %{
          server: module(),
          forums: module(),
          posts: module(),
          direct_messages: module(),
          retry_delay: non_neg_integer(),
          deadline: integer(),
          attempt_time: non_neg_integer(),
          claimant: String.t(),
          claim_lease: pos_integer(),
          drawn: (DrawEventPost.outcome() -> term())
        }

  @typedoc """
  The `DatePollClosed` the notice is for: its envelope ID, which the
  notice's marker names, the event, the Event version it produced, and the
  date poll that closed.
  """
  @type request :: %{
          envelope_id: String.t(),
          event_id: String.t(),
          event_version: pos_integer(),
          date_poll_id: String.t()
        }

  @typedoc """
  How it went for one organizer: the notice is sent (`:sent_past_cut` when
  the run could not tell whether a stopped run had sent it), a stopped run
  had sent it already, or Discord refuses it for them, with why.
  """
  @type told :: :sent | :sent_past_cut | :sent_already | {:refused, reason :: term()}

  @typedoc """
  How a run ended with nothing failed: how it went for each organizer with
  a Discord account, by PersonId, and the PersonIds of those with none; or
  why nobody was told (see the steps above).
  """
  @type outcome ::
          {:told, [{person_id :: String.t(), told()}], without_account :: [String.t()]}
          | :told_already
          | :poll_replaced
          | :event_gone
          | {:not_picking_a_date, status :: String.t()}

  @typedoc """
  Why a run failed: the post could not be drawn, with why and how telling
  the organizers went all the same; or the organizers could not all be
  told.
  """
  @type failure ::
          {:not_drawn, DrawEventPost.failure(), {:ok, outcome()} | {:error, notice_failure()}}
          | notice_failure()

  @typedoc """
  Why the organizers could not all be told: the event has no post recorded
  for the notice to link to, the step the server or Discord failed at, and
  why, or a failure that may pass with no time left to retry.
  """
  @type notice_failure ::
          :no_post_recorded
          | {:read_event
             | :claim_notice
             | :open_channel
             | :read_messages
             | :send_notice
             | :complete_notice, reason :: term()}
          | {:no_time_to_retry, notice_failure()}

  @doc "Tells the organizers of the event of `request` that its date poll closed, with `ports`."
  @spec run(ports(), request()) :: {:ok, outcome()} | {:error, failure()}
  def run(ports, request) do
    drawn = draw(ports, request.event_id)

    notice =
      Retry.once(ports, notify_if_waiting(ports, request), fn ->
        notify_if_waiting(ports, request)
      end)

    case drawn do
      {:ok, _outcome} -> notice
      {:error, failure} -> {:error, {:not_drawn, failure, notice}}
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

  defp notify_if_waiting(ports, %{date_poll_id: date_poll_id} = request) do
    case ports.server.get_event(request.event_id, nil) do
      {:ok,
       %Event{status: "picking_a_date", date_poll: %DatePoll{date_poll_id: ^date_poll_id}} = event} ->
        notify_if_posted(ports, event, request)

      {:ok, %Event{status: "picking_a_date"}} ->
        {:ok, :poll_replaced}

      {:ok, %Event{status: status}} ->
        {:ok, {:not_picking_a_date, status}}

      {:error, :not_found} ->
        {:ok, :event_gone}

      {:error, reason} ->
        {:error, {:read_event, reason}}
    end
  end

  defp notify_if_posted(_ports, %Event{forum_post: %EventForumPost{post_id: nil}}, _request),
    do: {:error, :no_post_recorded}

  defp notify_if_posted(ports, event, request) do
    {reachable, unreachable} = Enum.split_with(event.organizers, & &1.discord_user_id)
    without_account = Enum.map(unreachable, & &1.person_id)

    with {:ok, {:told, told}} <- claim_and_tell(ports, event, request, reachable),
         do: {:ok, {:told, told, without_account}}
  end

  defp claim_and_tell(_ports, _event, _request, []), do: {:ok, {:told, []}}

  defp claim_and_tell(ports, event, request, organizers) do
    notice = PollClosedNotice.notice(event, request.envelope_id)

    case ports.server.claim_one_time_effect(
           effect_of(request),
           ports.claimant,
           ports.claim_lease
         ) do
      # No run claimed it before: none can have sent any of it.
      {:ok, :first} ->
        tell_each(ports, request, organizers, &send_notice(ports, &1, notice, :sent))

      # A run claimed it and never completed it: it may have told some.
      {:ok, {:resumed, first_claimed_at}} ->
        tell_each(
          ports,
          request,
          organizers,
          &send_if_missing(ports, &1, notice, request.envelope_id, first_claimed_at)
        )

      # Another run may be sending it right now.
      {:ok, :held} ->
        {:error, {:claim_notice, :held}}

      {:ok, :completed} ->
        {:ok, :told_already}

      {:error, reason} ->
        {:error, {:claim_notice, reason}}
    end
  end

  # The notice of the domain event, as the server records it.
  defp effect_of(request),
    do: %{effect: @effect, event_id: request.event_id, event_version: request.event_version}

  # Tells each organizer with `send_in`, given their direct message channel.
  # One a retry may still tell keeps the notice claimed and not completed,
  # for the run that resumes it.
  defp tell_each(ports, request, organizers, send_in) do
    told = Enum.map(organizers, &{&1.person_id, tell(ports, &1, send_in)})

    case for {_person_id, {:error, failure}} <- told, do: failure do
      [] -> completed(ports, request, {:told, told})
      [failure | _more] -> {:error, failure}
    end
  end

  # A completion that fails fails the run, which a retry completes, its
  # lookups finding every notice sent.
  defp completed(ports, request, outcome) do
    case ports.server.complete_one_time_effect(effect_of(request)) do
      :ok -> {:ok, outcome}
      {:error, reason} -> {:error, {:complete_notice, reason}}
    end
  end

  # How it went for `organizer`: a step Discord refuses for them is an
  # answer, and any other failure the run's.
  defp tell(ports, organizer, send_in) do
    with {:ok, channel_id} <-
           step(:open_channel, ports.direct_messages.open_channel(organizer.discord_user_id)),
         {:ok, told} <- send_in.(channel_id) do
      told
    else
      {:error, {_step, {:refused, _reason} = refused}} -> refused
      {:error, _failure} = failed -> failed
    end
  end

  defp send_if_missing(ports, channel_id, notice, envelope_id, first_claimed_at) do
    read_page = &ports.direct_messages.read_messages_after(channel_id, &1)

    with {read, messages} when read in [:ok, :cut] <-
           step(:read_messages, StoppedRunMessages.since(first_claimed_at, read_page)) do
      cond do
        PollClosedNotice.sent?(messages, envelope_id) -> {:ok, :sent_already}
        read == :cut -> send_notice(ports, channel_id, notice, :sent_past_cut)
        true -> send_notice(ports, channel_id, notice, :sent)
      end
    end
  end

  defp send_notice(ports, channel_id, notice, sent_as) do
    with :ok <- step(:send_notice, ports.direct_messages.send_notice(channel_id, notice)),
         do: {:ok, sent_as}
  end

  # The answer of a call to Discord, its failure named by `step`.
  defp step(step, {:error, reason}), do: {:error, {step, reason}}
  defp step(_step, answer), do: answer
end
