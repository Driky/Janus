defmodule Bot.Discord.Infrastructure.ParticipationDeclinedHandler do
  @moduledoc """
  The handler of `ParticipationDeclined`: a Person answered Can't make it,
  so the event's status card must show the Declined count the server
  gives now, and, while it picks a date, its date poll's tally without the
  ballot of a voter who declined. It does what
  `Bot.Discord.Infrastructure.RosterChangedHandler` does, through the same
  step: it marks the card as changed in
  `Bot.Discord.Infrastructure.StatusCardEdits` and returns at once, and the
  status card edits redraw the card from the event as the server gives it
  then. Every other domain event is left alone.

  A Person who had no participation never was on the roster, so their
  decline records no `RosterChanged`, and this is the only domain event
  that has the card redrawn for it. A participant who was on the roster
  records a `RosterChanged` after it, in the same transaction, and both
  mark the card: marking is idempotent, and the first redraw reads the
  event with both already committed, but when the card was quiet the
  first mark starts a redraw at once and the second, arriving once it
  has started, has the card redrawn once more a window later, with the
  same counts (see the moduledoc of `StatusCardEdits`).

  It is not critical (see `Bot.Discord.Infrastructure.DomainEventHandler`)
  and leaves `critical?/0` out, as `RosterChangedHandler` does: it fails
  only when marking fails, and the redraw's own failures come after it
  returned, so marking it critical could not catch them. The counts
  converge: the next change to the counts, a Refresh or a cancel redraws
  them.
  """

  @behaviour Bot.Discord.Infrastructure.DomainEventHandler

  alias Bot.Discord.Infrastructure.StatusCardEdits
  alias Janus.Client.ParticipationDeclined

  @impl true
  def handle_event(%ParticipationDeclined{data: %{event_id: event_id}}),
    do: StatusCardEdits.mark(event_id)

  def handle_event(_domain_event), do: :ok
end
