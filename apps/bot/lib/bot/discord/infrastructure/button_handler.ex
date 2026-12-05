defmodule Bot.Discord.Infrastructure.ButtonHandler do
  @moduledoc """
  Answers the clicks on the buttons of one action. `ButtonRouter` calls the
  handler its route table names for the action in the clicked button's
  custom ID, with the button ID decoded from it, so a handler of an event's
  button gets the event ID from the click itself.

  The handler answers the interaction: Discord shows "This interaction
  failed" for a click that gets no answer within 3 seconds.
  """

  alias Bot.Discord.Domain.ButtonId
  alias Nostrum.Struct.Interaction

  @callback handle(Interaction.t(), ButtonId.t()) :: :ok
end
