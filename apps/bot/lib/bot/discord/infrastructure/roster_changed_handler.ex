defmodule Bot.Discord.Infrastructure.RosterChangedHandler do
  @moduledoc """
  The handler of `RosterChanged`: an event's roster changed (a Person
  joined it or left it, or a participant went from Interested to Going or
  back), so the event's status card must show the counts the server gives
  now, and, while it picks a date, its date poll's tally, which counts the
  ballots of the participants on the roster: without the ballot of a voter
  who left, and with it again once they are back. It marks the card as
  changed in `Bot.Discord.Infrastructure.StatusCardEdits` and returns at
  once: the stream handles one stream message after the other, so a handler
  that waited for the redraw would keep the changes that follow from
  collapsing into it. The status card edits redraw the card at once after a
  quiet spell, then at most once a window, from the event as the server gives
  it then. The redraw of a cancelled or done event's card draws its whole
  post, which closes and locks it again, and so does a redraw that read the
  event before the cancel or the archiving and reopened the post that closed,
  once it reads the event again, so a change handled after it, or at the same
  time, never leaves the post open (see
  `Bot.Discord.Application.UpdateStatusCard`). Every other domain event is
  left alone.

  The card is redrawn on `RosterChanged` alone, never on
  `InterestDeclared` or `AttendanceConfirmed`, which the server records
  before it in the same transaction: a click on Interested or Going costs
  at most one redraw of the card, not two. The `InterestDeclared` and
  `AttendanceConfirmed` handlers
  (`Bot.Discord.Infrastructure.InterestDeclaredHandler`,
  `Bot.Discord.Infrastructure.AttendanceConfirmedHandler`) only make the
  Person follow the post, with two edits of the card's text outside the
  status card edits, and the redraw, which sends an empty text, clears a
  mention they could not edit away. `ParticipationDeclined` has a handler of
  its own, `Bot.Discord.Infrastructure.ParticipationDeclinedHandler`, which
  marks the card the same way, since a decline by a Person who had no
  participation records no `RosterChanged` yet changes the Declined count.

  Marking a card is idempotent, and a redraw counts every change marked
  before it started. A redraw that fails is logged by the status card
  edits, with what fixes it, never here: this handler has returned by
  then. A change marked but not redrawn when the bot stops is not
  redrawn until the next change to the event's counts, tally or place, or the
  organizer's Refresh on the setup card, which draws the whole post,
  since the stream's checkpoint has moved past it.

  It is not critical (see `Bot.Discord.Infrastructure.DomainEventHandler`)
  and leaves `critical?/0` out: it fails only when marking fails, and
  the redraw's own failures come after it returned, so marking it
  critical could not catch them. The counts converge: the next change to
  the roster, a Refresh or a cancel redraws them.
  """

  @behaviour Bot.Discord.Infrastructure.DomainEventHandler

  alias Bot.Discord.Infrastructure.StatusCardEdits
  alias Janus.Client.RosterChanged

  @impl true
  def handle_event(%RosterChanged{data: %{event_id: event_id}}),
    do: StatusCardEdits.mark(event_id)

  def handle_event(_domain_event), do: :ok
end
