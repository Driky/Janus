defmodule Bot.Discord.Infrastructure.EventPublishedHandler do
  @moduledoc """
  The handler of `EventPublished`: an event was published, so the bot
  draws its forum post (`Bot.Discord.Infrastructure.EventPosts`), which
  creates it with its status card and tag in the forum fixed at publish,
  and records it. Every other domain event is left alone.

  A run converges, so the handler is idempotent: a second delivery, or a
  second bot of an overlapping deploy, finds the post recorded, or by its
  post marker, and redraws it. The draw's outcomes with nothing to draw,
  now or ever, return `:ok`, so they never freeze the Event: the event is
  not published, or its post is gone, which the draw returns as done; or
  the event has no post and took place (`{:no_status_tag, status}` for a
  status `Bot.Discord.Domain.ForumLock.never_tagged?/1` says), which no
  retry of this domain event can change: Took place has no tag, which a
  locked forum refuses a post without, and the status never goes back to
  one with a tag; it goes on to Done, whose `EventArchived` handler draws
  the post, closed and locked. The handler then logs a warning saying the
  event gets no post until it is done. Any
  other status without a tag is a failure, so the Event freezes until a
  later bot that has a tag for it heals it on a retry (the generated
  client refuses a status it does not know before the draw, which is a
  failure too).

  It is critical (see `Bot.Discord.Infrastructure.DomainEventHandler`):
  skipping a failed draw loses the post for good in practice. No later
  domain event of the Event comes without the post, since a
  `RosterChanged`, or an `InterestDeclared` whose follow draws a post
  with none recorded, needs a click on its Interested button (no web
  client declares interest yet), so only the organizer's Refresh on the setup
  card, or a cancel, would draw it, and that card may be gone: it is
  ephemeral, and with no post there is no Details to open it again from,
  only `/event view` or the event list. A failure is logged here, with what fixes it, and returned,
  so the dispatcher logs and counts it and the stream freezes the Event:
  it holds back the Event's later stream messages while the server
  retries this domain event with a growing delay, and alerts the Janus
  admin when the failure lasts (see the design's Holding back and
  Handler failures). A tag or permission lost in the forum heals at the
  next retry once `/setup` is run again, or at once when a Refresh then
  draws the post. A forum deleted, or the bot removed from the Discord
  server, does not heal: the Event stays frozen until a Janus admin
  dismisses its head.

  Meanwhile the organizer's Refresh draws the whole post of every
  published event, recorded or not. Once it drew the post of a frozen
  Event, it asks the server to retry the Event now
  (`Bot.Discord.Infrastructure.SetupCardEvent`), so the Event's held
  stream messages, such as the roster changes that move the post's
  counts, need not wait for the next scheduled retry, up to 10 minutes by
  default (the server's `max_retry_delay`).
  """

  @behaviour Bot.Discord.Infrastructure.DomainEventHandler

  alias Bot.Discord.Domain.ForumLock
  alias Bot.Discord.Infrastructure.EventPosts
  alias Janus.Client.EventPublished

  require Logger

  @impl true
  def critical?, do: true

  @impl true
  def handle_event(%EventPublished{data: %{event_id: event_id}}) do
    case EventPosts.draw(event_id) do
      {:error, {:no_status_tag, status}} = drawn ->
        if ForumLock.never_tagged?(status),
          do: no_post_ever(event_id, status),
          else: logged(drawn, event_id)

      drawn ->
        logged(drawn, event_id)
    end
  end

  def handle_event(_domain_event), do: :ok

  # No retry can create the post: a locked forum requires a tag on every
  # post, and a status that is never tagged never goes back to one that
  # has a tag. Its archiving draws the post once it is done, so the Event
  # does not freeze over it.
  defp no_post_ever(event_id, status) do
    Logger.warning(EventPosts.no_post_ever(event_id, status))

    :ok
  end

  defp logged(drawn, event_id) do
    with {:error, failure} = failed <- drawn do
      Logger.error(
        "Drawing the forum post of event #{event_id} failed: #{EventPosts.describe(failure)}. " <>
          "Meanwhile the organizer's Refresh on the setup card draws it."
      )

      failed
    end
  end
end
