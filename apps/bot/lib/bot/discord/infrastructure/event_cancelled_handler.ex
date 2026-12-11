defmodule Bot.Discord.Infrastructure.EventCancelledHandler do
  @moduledoc """
  The handler of `EventCancelled`: an event was cancelled, so the bot
  draws its forum post (`Bot.Discord.Infrastructure.EventPosts`), which
  redraws the status card to say the event is off, with no Interested
  button, gives the post the Cancelled tag, then closes and locks it, so
  only moderators write in it again. Discord refuses to edit a closed
  post, so the post is written first and closed last. Every other domain
  event is left alone.

  A draft cancelled before it was published has no post: a reader acting
  for no Person does not see it, and nothing is drawn. A published event
  whose post was never recorded gets one: the draw finds it by its post
  marker or creates it, records it, then closes and locks it. Its post
  goes unrecorded when its `EventPublished` handler failed and a Janus
  admin dismissed that domain event, when that handler failed before it
  was critical, or when the freeze itself failed three times (the server
  unreachable), so that the server parked the `EventPublished` stream
  message as a crash and the stream moved past it with no Event frozen.
  The draw's outcomes with nothing to draw, now or ever, return `:ok`, so
  they never freeze the Event: the event is not published, or its post
  is gone, which the draw returns as done; or the event has no post and
  the server reads it in a status the bot has no tag for, one a newer
  server added (`{:no_status_tag, status}`; a cancelled event keeps its
  Cancelled tag, so only then), which no retry can change: the handler
  logs a warning saying the event will not get a post.

  A run converges, so the handler is idempotent: a second delivery, or a
  second bot of an overlapping deploy, reopens the closed post (its lock
  kept), redraws it and closes it again. The draw closes and locks the
  post on every way out once it is open, its status card gone or a step
  refused included. A `RosterChanged` handled after the cancel draws the
  whole post too, and one whose redraw read the event before the cancel
  and reopened the post reads the event again and draws the whole post
  then, as does any run of `Bot.Discord.Application.DrawEventPost` that
  reopened the post (see `Bot.Discord.Application.UpdateStatusCard`), so
  neither leaves a cancelled event's post open.

  It is critical (see `Bot.Discord.Infrastructure.DomainEventHandler`):
  skipping a failed draw leaves the post open, saying the event is on,
  with its Interested button, for good, since a cancelled event gets
  almost no later domain event that would redraw it. A failure is logged
  here, with what fixes it, and returned, so the dispatcher logs and
  counts it and the stream freezes the Event: the server retries this
  domain event with a growing delay until the draw succeeds, and alerts
  the Janus admin when the failure lasts (see the design's Holding back
  and Handler failures). A tag or permission lost in the forum heals at
  the next retry once `/setup` is run again, or at once when a Refresh
  then draws the post. A forum deleted, or the bot removed from the
  Discord server, does not heal: the Event stays frozen until a Janus
  admin dismisses its head. The cancel is normally the Event's last
  domain event, so the freeze holds back little. Meanwhile the
  organizer's Refresh on the setup card draws the whole post again, and
  so closes it, then asks the server to retry the frozen Event now (see
  `Bot.Discord.Infrastructure.SetupCardEvent`).
  """

  @behaviour Bot.Discord.Infrastructure.DomainEventHandler

  alias Bot.Discord.Infrastructure.EventPosts
  alias Janus.Client.EventCancelled

  require Logger

  @impl true
  def critical?, do: true

  @impl true
  def handle_event(%EventCancelled{data: %{event_id: event_id}}) do
    case EventPosts.draw(event_id) do
      {:error, {:no_status_tag, status}} -> no_post_ever(event_id, status)
      drawn -> logged(drawn, event_id)
    end
  end

  def handle_event(_domain_event), do: :ok

  # No retry can create the post: a locked forum requires a tag on every
  # post, and the server reads the event in a status the bot has no tag
  # for. Nothing can be drawn, ever, so the Event does not freeze.
  defp no_post_ever(event_id, status) do
    Logger.warning(
      "The cancelled event #{event_id} has no forum post, and its status, #{status}, has no " <>
        "tag to create one with, so it will not get a post."
    )

    :ok
  end

  defp logged(drawn, event_id) do
    with {:error, failure} = failed <- drawn do
      Logger.error(
        "Drawing the forum post of cancelled event #{event_id} failed: " <>
          "#{EventPosts.describe(failure)}. Meanwhile the organizer's Refresh on the setup card " <>
          "draws it."
      )

      failed
    end
  end
end
