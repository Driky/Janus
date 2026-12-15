defmodule Bot.Discord.Infrastructure.AvailabilitySubmittedHandler do
  @moduledoc """
  The handler of `AvailabilitySubmitted`: a participant cast their first
  ballot in an event's date poll, so the event's status card must show the
  tally the server gives now. It does what
  `Bot.Discord.Infrastructure.RosterChangedHandler` does, through the same
  step: it marks the card as changed in
  `Bot.Discord.Infrastructure.StatusCardEdits` and returns at once, and the
  status card edits redraw the card, batched, from the event and its poll
  as the server gives them then, so every ballot cast before the redraw
  started is in it. A ballot that replaces one is
  `Bot.Discord.Infrastructure.AvailabilityChangedHandler`'s. Every other
  domain event is left alone.

  It is not critical (see `Bot.Discord.Infrastructure.DomainEventHandler`)
  and leaves `critical?/0` out, as `RosterChangedHandler` does: it fails
  only when marking fails, and the redraw's own failures come after it
  returned, so marking it critical could not catch them. The tally
  converges: the next ballot, the next change to the roster, the poll's
  close or a Refresh redraws it whole.
  """

  @behaviour Bot.Discord.Infrastructure.DomainEventHandler

  alias Bot.Discord.Infrastructure.StatusCardEdits
  alias Janus.Client.AvailabilitySubmitted

  @impl true
  def handle_event(%AvailabilitySubmitted{data: %{event_id: event_id}}),
    do: StatusCardEdits.mark(event_id)

  def handle_event(_domain_event), do: :ok
end
