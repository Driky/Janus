defmodule Bot.Discord.Infrastructure.ButtonHandler do
  @moduledoc """
  Answers the clicks on the buttons of one action. A handler implements
  only these callbacks: `Bot.Discord.Infrastructure.ButtonRouter` names it
  in its route table, which the build checks, and runs every click
  through `Bot.Discord.Infrastructure.InteractionHandling`, which sends the
  handler's `c:acknowledgement/2` within Discord's 3 seconds, then
  resolves the acting Person, a click being an interaction that may be
  the member's first, then calls `c:handle/3` with that resolution, unless
  the acknowledgement was the whole answer. A handler neither answers Discord first nor resolves the Person itself:
  the interaction handling's module doc lists the build check and the
  tests that catch one that does.

  Both callbacks get the button ID decoded from the clicked button's
  custom ID, so a handler of an event's button gets the event ID from the
  click itself. The route table says whether the action is tied to an
  event, and the router hands the handler only clicks that agree: an event
  ID when the route says `:event`, none when it says `:no_event`.

  `c:handle/3` gets the resolution of the acting Person
  (`t:Bot.Discord.Infrastructure.ActingPerson.resolution/0`): the member
  and their Person, the member alone when the server could not resolve
  the Person, or `:error` after a crash.

  The acknowledgement is the handler's answer: a deferred update (type 6)
  when it edits the message the button sits on, as Ping again and Refresh
  do, a private message (type 4, flag 64) when that is the whole answer,
  as My to-do list's is, or a form (type 9), which Discord opens only as
  a click's first answer, as New event's is. An acknowledgement may read
  what it needs to build itself, such as the time zone that prefills New
  event's form, with a timeout that keeps it within Discord's 3 seconds;
  such a read has no side effect and is not the resolution of the acting
  Person, which the interaction handling still does after it.
  `c:acknowledgement/2` returns `{:answer_later, response}` when
  `c:handle/3` answers, by editing what the response deferred, and
  `{:answered, response, answer}` when the response is the whole answer,
  with how it answered (`:done`, or `{:refused, reason}` as for the "not
  ready yet" message of My to-do list): such a handler has no
  `c:handle/3`. `c:handle/3` returns how the click ended (see
  `Bot.Discord.Infrastructure.InteractionOutcome`), which the interaction
  log writes. A refused acknowledgement ends the click before
  `c:handle/3`. A handler that
  crashes is logged as an error naming the interaction and the action, and
  the click is left as the handler left it, so a handler that must always
  edit its deferred response guards its own risky steps.

  Each click is its own interaction, handled in its own process, and
  nothing orders the handlers of quick repeated clicks: their edits of the
  same message can land in any order, an earlier click's after a later
  one's. A handler must not assume its edit is the last one.
  """

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Infrastructure.ActingPerson
  alias Bot.Discord.Infrastructure.InteractionHandling
  alias Bot.Discord.Infrastructure.InteractionOutcome
  alias Nostrum.Struct.Interaction

  @doc "The interaction response to send first, within Discord's 3 seconds."
  @callback acknowledgement(Interaction.t(), ButtonId.t()) ::
              InteractionHandling.acknowledgement()

  @doc "The click's work, once it is acknowledged and the acting Person resolved."
  @callback handle(Interaction.t(), ButtonId.t(), ActingPerson.resolution()) ::
              InteractionOutcome.work()

  @optional_callbacks handle: 3
end
