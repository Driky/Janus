defmodule Bot.Discord.Infrastructure.SelectHandler do
  @moduledoc """
  Answers the picks in the dropdowns (Discord's string selects) of one
  action, as `Bot.Discord.Infrastructure.ButtonHandler` answers the
  clicks on buttons, under the same rules: a handler implements only
  these callbacks, `Bot.Discord.Infrastructure.SelectRouter` names it in
  its route table, which the build checks, and runs every pick through
  `Bot.Discord.Infrastructure.InteractionHandling`, which sends the
  handler's `c:acknowledgement/2` within Discord's 3 seconds, then
  resolves the acting Person, then calls `c:handle/3` with that
  resolution, unless the acknowledgement was the whole answer.

  Both callbacks get the button ID decoded from the dropdown's custom ID,
  whose format and rules are a button's (`Bot.Discord.Domain.ButtonId`);
  what the member picked is in the interaction, the values of the options
  picked (`interaction.data.values`), which Discord hands back as the
  dropdown carried them, a value the bot posted or anything else.
  """

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Infrastructure.ActingPerson
  alias Bot.Discord.Infrastructure.InteractionHandling
  alias Bot.Discord.Infrastructure.InteractionOutcome
  alias Nostrum.Struct.Interaction

  @doc "The interaction response to send first, within Discord's 3 seconds."
  @callback acknowledgement(Interaction.t(), ButtonId.t()) ::
              InteractionHandling.acknowledgement()

  @doc "The pick's work, once it is acknowledged and the acting Person resolved."
  @callback handle(Interaction.t(), ButtonId.t(), ActingPerson.resolution()) ::
              InteractionOutcome.work()

  @optional_callbacks handle: 3
end
