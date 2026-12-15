defmodule Bot.Discord.Infrastructure.PlaceSetHandler do
  @moduledoc """
  The handler of `PlaceSet`: an organizer set the place of an event,
  changed it or cleared it, so the event's status card must show the
  place the server gives now. It marks the card as changed by a change
  to the place (`Bot.Discord.Infrastructure.StatusCardEdits.mark_place/2`)
  and returns at once, as `Bot.Discord.Infrastructure.RosterChangedHandler`
  does for a change to the roster: the status card edits batch the
  redraws of a card, which read the event as the server gives it when
  they run, so a place set and a roster changed within a window cost one
  edit. A cancelled or done event's card is redrawn by drawing its whole post,
  which keeps it closed and locked (see
  `Bot.Discord.Application.UpdateStatusCard`).

  A draft's place can be set too, and a draft has no post: its redraw
  reads the event as a reader acting for no Person, which the server
  answers that there is none, so it draws nothing, and nothing is
  logged as failed. A bot behind on the stream may read a draft's
  `PlaceSet` once the draft is published, before it handles its
  `EventPublished`: the redraw then reads the event published with no
  post recorded, and leaves it to publishing's handler, which draws the
  post with its place, rather than race it to create one. Unlike a
  change to the roster or a ballot, a change to the place alone never draws
  a missing post: the next change to the roster, the next ballot, or the
  organizer's Refresh, does. Every other domain event is left alone.

  A change marked but not redrawn when the bot stops is not redrawn until
  the next change to the event's place or roster, the next ballot in its
  date poll, or the organizer's Refresh on the setup card, which draws the whole post, since the
  stream's checkpoint has moved past it.

  It is not critical (see `Bot.Discord.Infrastructure.DomainEventHandler`)
  and leaves `critical?/0` out, as `RosterChangedHandler` does: it fails
  only when marking fails, and the redraw's own failures come after it
  returned, so marking it critical could not catch them. The place
  converges: the next change to the counts, the tally or the place, a
  Refresh, a cancel or the archiving redraws it.
  """

  @behaviour Bot.Discord.Infrastructure.DomainEventHandler

  alias Bot.Discord.Infrastructure.StatusCardEdits
  alias Janus.Client.PlaceSet

  @impl true
  def handle_event(%PlaceSet{data: %{event_id: event_id}}),
    do: StatusCardEdits.mark_place(event_id)

  def handle_event(_domain_event), do: :ok
end
