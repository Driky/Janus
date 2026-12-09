defmodule Bot.Discord.Infrastructure.ModalHandler do
  @moduledoc """
  Answers the submissions of one form (a modal, in Discord's API). A
  handler implements only these callbacks:
  `Bot.Discord.Infrastructure.ModalRouter` names it in its route table,
  which the build checks, and runs every submission through
  `Bot.Discord.Infrastructure.InteractionHandling`, which sends the
  handler's `c:acknowledgement/2` within Discord's 3 seconds, then resolves
  the acting Person, then calls `c:handle/3` with that resolution, unless
  the acknowledgement was the whole answer. A
  handler neither answers Discord first nor resolves the Person itself:
  the interaction handling's module doc lists the build check and the
  tests that catch one that does.

  A form's custom ID follows the format of a button's
  (`Bot.Discord.Domain.ButtonId`): an action, and for a form tied to an
  event, its ID. Both callbacks get it decoded, and the router hands the
  handler only submissions whose custom ID agrees with its route's tie to
  an event.

  Discord cannot answer a submission with another form, so the
  acknowledgement is a deferred reply (type 5) or update (type 6), or the
  whole answer (type 4). The acknowledgement and `c:handle/3` return how
  the submission ended, as a button handler's do
  (`Bot.Discord.Infrastructure.ButtonHandler`). A handler that edits its deferred reply edits it
  after a crash of its own work too, guarding its own risky steps.
  """

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Infrastructure.ActingPerson
  alias Bot.Discord.Infrastructure.InteractionHandling
  alias Bot.Discord.Infrastructure.InteractionOutcome
  alias Nostrum.Struct.Interaction

  @doc "The interaction response to send first, within Discord's 3 seconds."
  @callback acknowledgement(Interaction.t(), ButtonId.t()) ::
              InteractionHandling.acknowledgement()

  @doc "The submission's work, once it is acknowledged and the acting Person resolved."
  @callback handle(Interaction.t(), ButtonId.t(), ActingPerson.resolution()) ::
              InteractionOutcome.work()

  @optional_callbacks handle: 3
end
