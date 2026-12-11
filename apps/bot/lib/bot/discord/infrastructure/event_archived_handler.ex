defmodule Bot.Discord.Infrastructure.EventArchivedHandler do
  @moduledoc """
  The handler of `EventArchived`: an event that took place with no
  expenses is done, over for good, so the bot draws its forum post
  (`Bot.Discord.Infrastructure.EventPosts`), which redraws the status card
  to say it took place, with no Interested button, gives the post the Done
  tag, then closes and locks it, so only moderators write in it again, as
  the `EventCancelled` handler does for an event that is off. Discord
  refuses to edit a closed post, so the post is written first and closed
  last. Every other domain event is left alone.

  A done event whose post was never recorded (its `EventPublished`
  handler failed) gets one: the draw finds it by its post marker or
  creates it, records it, then closes and locks it.

  A run converges, so the handler is idempotent: a second delivery, a
  second bot of an overlapping deploy, or the server's retry of a frozen
  Event, reopens the closed post (its lock kept), redraws it and closes
  it again. The draw's outcomes with nothing to draw return `:ok`, so
  they never freeze the Event: the server no longer shows the event, or
  its post is gone, which the draw returns as done. A done event always
  has the Done tag, so every other outcome that is not done is a failure.

  It is critical (see `Bot.Discord.Infrastructure.DomainEventHandler`),
  by the second rule, as the `EventCancelled` handler is: skipping a
  failed draw leaves the post open, saying the event is on, with its
  Interested and Can't make it buttons, for good, since the archiving is
  the Event's last domain event and none later would redraw it. A
  failure is logged here, with what fixes it, and returned, so the
  dispatcher logs and counts it and the stream freezes the Event: the
  server retries this domain event with a growing delay until the draw
  succeeds, and alerts the Janus admin when the failure lasts (see the
  design's Holding back and Handler failures). A tag or permission lost
  in the forum heals at the next retry once `/setup` is run again, or at
  once when a Refresh then draws the post. A forum deleted, or the bot
  removed from the Discord server, does not heal: the Event stays frozen
  until a Janus admin dismisses its head. Being the last domain event,
  its freeze holds back nothing else. Meanwhile the organizer's Refresh
  on the setup card draws the whole post again, and so closes it, then
  asks the server to retry the frozen Event now (see
  `Bot.Discord.Infrastructure.SetupCardEvent`). Every later drawing of the post (a
  change to the roster or the place, Refresh, Publish clicked again) closes
  and locks it again, as for a cancelled event, and a run that read the
  event before it was archived reads it again once done with the post and
  draws it again as done (see `Bot.Discord.Application.DrawEventPost` and
  `Bot.Discord.Application.UpdateStatusCard`).
  """

  @behaviour Bot.Discord.Infrastructure.DomainEventHandler

  alias Bot.Discord.Infrastructure.EventPosts
  alias Janus.Client.EventArchived

  require Logger

  @impl true
  def critical?, do: true

  @impl true
  def handle_event(%EventArchived{data: %{event_id: event_id}}) do
    with {:error, failure} = failed <- EventPosts.draw(event_id) do
      Logger.error(
        "Drawing the forum post of done event #{event_id} failed: " <>
          "#{EventPosts.describe(failure)}. Meanwhile the organizer's Refresh on the setup card " <>
          "draws it."
      )

      failed
    end
  end

  def handle_event(_domain_event), do: :ok
end
