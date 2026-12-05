defmodule Bot.Discord.Infrastructure.ButtonHandler do
  @moduledoc """
  Answers the clicks on the buttons of one action. `ButtonRouter` calls the
  handler its route table names for the action in the clicked button's
  custom ID, with the button ID decoded from it, so a handler of an event's
  button gets the event ID from the click itself. The route table says
  whether the action is tied to an event, and the router hands the handler
  only clicks that agree: an event ID when the route says `:event`, none
  when it says `:no_event`.

  The handler answers the interaction itself: Discord shows "This
  interaction failed" for a click that gets no answer within 3 seconds.
  The router does not answer for it, not even after a crash: it cannot
  know whether the handler answered before it crashed, and Discord takes
  only one answer. A handler that raises, exits or throws is logged as an
  error naming the interaction and the action, and the click is left as
  the handler left it, so a handler that must always answer, as one that
  defers first, guards its own risky steps.

  A click is an interaction with the bot, and may be the member's first, so
  every handler resolves the acting Person, as every interaction does: right
  after its answer to Discord, it calls
  `Bot.Discord.Infrastructure.ActingPerson.resolve/1`, which never raises
  and logs its own failures. The Ping again handler does so through
  `Bot.Discord.Infrastructure.PingReply`.

  Each click is its own interaction, handled in its own process, and
  nothing orders the handlers of quick repeated clicks: their edits of the
  same message can land in any order, an earlier click's after a later
  one's. A handler must not assume its edit is the last one.
  """

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Infrastructure.ActingPerson
  alias Nostrum.Struct.Interaction

  @doc "The interaction response to send first, within Discord's 3 seconds."
  @callback acknowledgement(Interaction.t(), ButtonId.t()) :: map()

  @doc "The click's work, once it is acknowledged and the acting Person resolved."
  @callback handle(Interaction.t(), ButtonId.t(), ActingPerson.resolution()) :: :ok
end
