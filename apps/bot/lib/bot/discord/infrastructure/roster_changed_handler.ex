defmodule Bot.Discord.Infrastructure.RosterChangedHandler do
  @moduledoc """
  The handler of `RosterChanged`: an event's roster changed (a Person
  joined it or left it, or a participant went from Interested to Going or
  back), so the bot draws the event's forum post again
  (`Bot.Discord.Infrastructure.EventPosts`), whose status card shows the
  counts the server gives now. Every other domain event is left alone.

  No handler of the bot acts on `InterestDeclared`, which every handler
  leaves alone: the server records a `RosterChanged` after it, in the
  same transaction, and this handler redraws the card on that one, so a
  click on Interested costs one redraw of the post, not two.

  A run converges on the event's current state, so the handler is
  idempotent, and a redraw counts every change made before it. A failure
  is logged here, with what fixes it, and returned, so the dispatcher logs
  and counts it and the stream moves on (see the design's Handler
  failures). Until later handlers touch the event, the next change to its
  roster, or the organizer's Refresh on the setup card, is what redraws
  the card.
  """

  @behaviour Bot.Discord.Infrastructure.DomainEventHandler

  alias Bot.Discord.Infrastructure.EventPosts
  alias Janus.Client.RosterChanged

  require Logger

  @impl true
  def handle_event(%RosterChanged{data: %{event_id: event_id}}) do
    with {:error, failure} = failed <- EventPosts.draw(event_id) do
      Logger.error(
        "Redrawing the forum post of event #{event_id} after a change to its roster failed: " <>
          "#{EventPosts.describe(failure)}. The next change to the event's roster, or the " <>
          "organizer's Refresh on the setup card, redraws it."
      )

      failed
    end
  end

  def handle_event(_domain_event), do: :ok
end
