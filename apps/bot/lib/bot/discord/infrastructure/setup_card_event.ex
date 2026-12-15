defmodule Bot.Discord.Infrastructure.SetupCardEvent do
  @moduledoc """
  Reads the event a setup card shows, for the Person who clicked, as
  Refresh does, and as Publish does once the event is no longer a draft.

  It is also the repair path of an event's forum post: for every
  published event it reads (one with a forum post reference; a draft has
  none, and nothing is drawn for it), it draws the whole post
  (`Bot.Discord.Infrastructure.EventPosts.draw/1`, which races safely
  with the domain event handlers and the status card edits).

  With no post recorded, as when the `EventPublished` handler failed and
  the server is still retrying it, the Event frozen meanwhile, the draw
  finds or creates the post, then the event is read again, so the card
  names the post: the post is drawn without waiting for the server's
  next retry. A draw that fails does not fail the card: it shows the
  event as read, its post on its way, and the failure is logged. An
  event that took place with no post (a status
  `Bot.Discord.Domain.ForumLock.never_tagged?/1` says) will never get
  one: no draw can create it, so the card says so, and the log says it
  as the `EventPublished` handler does.

  With a post recorded, the draw reopens it when it is closed (its lock
  kept), edits its status card, changes its title and tag when they
  differ, closes and locks a cancelled or done event's post again, and sweeps
  the forum for duplicates: it repairs what a change to the counts,
  the tally or the place, which only edits the status card, never does (a
  status change that reached the bot through no domain event it handles, a
  duplicate whose delete Discord refused, a sweep that stopped) and a status
  card redraw of the status card edits that failed or was lost. The event is not read again:
  the server keeps the first post recorded, so the card names the same post.
  A draw that fails does not fail the card either: it shows the event as
  read, and the failure is logged, saying that another Refresh draws the post
  again. A post gone from Discord is logged by `EventPosts`, and the card
  shows the event as read.

  Once a draw succeeded for an event the read says is frozen (its
  `frozen`), the draw having repaired what its head failed on, the
  server is asked to retry the Event now (the server port's
  `retry_frozen_event/1`), so the stream messages it holds back for the
  Event, such as the roster changes that move the post's counts, need
  not wait for the next scheduled retry, up to 10 minutes by default (the
  server's `max_retry_delay`). The server does
  nothing when the Event is not frozen any more or a retry of it is in
  flight. A failed call is logged by the server client and changes
  nothing for the organizer: the server retries on its schedule all the
  same. No retry is asked for after a draw that failed, which repaired
  nothing.

  The draw of a recorded post makes about five Discord requests (the
  post and the forum read, the status card edited, the forum's open
  posts and a page of its closed ones listed), more when it reopens or
  retitles the post or finds duplicates. Only an organizer's click
  triggers it, so it runs outside the status card edits' budget of
  requests, as publishing does. Its deadline is the stream's handler
  timeout, which `EventPosts` gives it, and the click it runs for was
  acknowledged with a deferred update first, so a draw of a few seconds
  keeps the interaction alive. It may race a redraw of the same status
  card by the status card edits: both read the event when they run, so
  the card ends up right after the next change to its counts, tally or
  place, or Refresh.

  The card is private and ephemeral: gone once the organizer dismissed it
  or reloaded Discord. Setup card on the event's Overview tab opens it
  again (`Bot.Discord.Infrastructure.OpenSetupCardButton`, which draws no
  post, its Refresh does), the tab itself opened by Details, or, while
  the event has no post, by `/event view` or the event list. Until an
  organizer does, nothing draws that post but a later domain event
  handler for the event (for a recorded post, nothing but a change to the
  counts, the tally or the place, which edits the status card alone), or the
  server's next retry of a frozen Event, and only the log says so.
  """

  alias Bot.Discord.Application.ReadEvent
  alias Bot.Discord.Application.Server
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventForumPost
  alias Bot.Discord.Domain.ForumLock
  alias Bot.Discord.Infrastructure.EventPosts

  require Logger

  @doc """
  The event `event_id` as the Person `person` may see it, its whole post
  drawn first when it is published.
  """
  @spec read(String.t(), Server.resolved_person()) ::
          {:ok, Event.t()} | {:error, Server.read_failure()}
  def read(event_id, person) do
    with {:ok, event} <- ReadEvent.run(server(), event_id, person) do
      case event do
        %Event{forum_post: %EventForumPost{post_id: nil}} -> repair(event, person)
        %Event{forum_post: %EventForumPost{}} -> redraw(event)
        %Event{} -> {:ok, event}
      end
    end
  end

  # No post recorded: drawn, then the event read again, so the card names
  # the post the draw recorded.
  defp repair(%Event{event_id: event_id} = event, person) do
    case EventPosts.draw(event_id) do
      :ok ->
        :ok = retry_now(event)
        ReadEvent.run(server(), event_id, person)

      {:error, {:no_status_tag, status} = failure} ->
        if ForumLock.never_tagged?(status),
          do: no_post_ever(event),
          else: draw_failed(event, failure)

      {:error, failure} ->
        draw_failed(event, failure)
    end
  end

  # No draw can create the post of an event that is never tagged: the
  # card says it gets none until it is done, from the event as read.
  defp no_post_ever(%Event{event_id: event_id, status: status} = event) do
    Logger.warning(EventPosts.no_post_ever(event_id, status) <> " The setup card says so.")

    {:ok, event}
  end

  defp draw_failed(%Event{event_id: event_id} = event, failure) do
    Logger.warning(
      "Drawing the forum post of event #{event_id} from a setup card failed: " <>
        "#{EventPosts.describe(failure)}. The card shows the post on its way."
    )

    {:ok, event}
  end

  # A post recorded, which no later record replaces: drawn whole, the
  # event as read naming it still.
  defp redraw(%Event{event_id: event_id, forum_post: %EventForumPost{post_id: post_id}} = event) do
    case EventPosts.draw(event_id) do
      :ok ->
        :ok = retry_now(event)
        {:ok, event}

      {:error, failure} ->
        Logger.warning(
          "Redrawing the forum post #{post_id} of event #{event_id} from a setup card failed: " <>
            "#{EventPosts.describe(failure)}. The card shows the event as read; another " <>
            "Refresh of the card draws the post again."
        )

        {:ok, event}
    end
  end

  # The draw repaired what the frozen Event's head failed on: the server
  # retries it now rather than on its schedule.
  defp retry_now(%Event{frozen: true, event_id: event_id}) do
    _asked = server().retry_frozen_event(event_id)
    :ok
  end

  defp retry_now(%Event{}), do: :ok

  defp server, do: Application.fetch_env!(:bot, :server)
end
