defmodule Bot.Discord.Infrastructure.KeepEventButton do
  @moduledoc """
  The handler of the Keep it button (`keep_event:<event_id>`, see
  `Bot.Discord.Domain.SetupCard.cancel_confirmation/1`), on the private
  confirmation a click on Cancel event answers. Its acknowledgement is the
  whole answer: the confirmation, updated in place (interaction response
  type 7), says nothing changed, with no button left to click. The server
  is asked nothing. Then, like every interaction, the click resolves the
  acting Person (see `Bot.Discord.Infrastructure.InteractionHandling`),
  and the handler has nothing left to do.
  """

  @behaviour Bot.Discord.Infrastructure.ButtonHandler

  alias Bot.Discord.Domain.SetupCard

  # Updates the message the button sits on, the private confirmation.
  @update_message 7

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def acknowledgement(_interaction, _button_id),
    do:
      {:answered, %{type: @update_message, data: %{content: SetupCard.kept(), components: []}},
       :done}
end
