defmodule Bot.Discord.Infrastructure.AvailabilityChangedHandler do
  @moduledoc """
  The handler of `AvailabilityChanged`: a participant replaced the ballot
  they had cast in an event's date poll by a different one, so the event's
  status card must show the tally the server gives now. It marks the card
  as changed and returns at once, as
  `Bot.Discord.Infrastructure.AvailabilitySubmittedHandler` does for a
  first ballot, and the status card edits
  (`Bot.Discord.Infrastructure.StatusCardEdits`) redraw the card. The same
  ballot cast again records no domain event, so redraws nothing. Every
  other domain event is left alone.

  It is not critical (see `Bot.Discord.Infrastructure.DomainEventHandler`)
  and leaves `critical?/0` out, for the reasons
  `AvailabilitySubmittedHandler` gives: the next ballot, the next change
  to the roster, the poll's close or a Refresh redraws the tally whole.
  """

  @behaviour Bot.Discord.Infrastructure.DomainEventHandler

  alias Bot.Discord.Infrastructure.StatusCardEdits
  alias Janus.Client.AvailabilityChanged

  @impl true
  def handle_event(%AvailabilityChanged{data: %{event_id: event_id}}),
    do: StatusCardEdits.mark(event_id)

  def handle_event(_domain_event), do: :ok
end
