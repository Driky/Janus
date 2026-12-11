defmodule Bot.Discord.Infrastructure.ModeButton do
  @moduledoc """
  The handler of the buttons that choose a new event's mode
  (`Bot.Discord.Domain.ModeChoice`): Fixed date (`draft_event`) opens the
  New event form, and Call for interest (`draft_call_for_interest`) the
  Call for interest form. It answers as `Bot.Discord.Infrastructure.NewEventForm`
  does for the mode of the button clicked.
  """

  @behaviour Bot.Discord.Infrastructure.ButtonHandler

  alias Bot.Discord.Domain.ModeChoice
  alias Bot.Discord.Infrastructure.NewEventForm

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def acknowledgement(interaction, button_id),
    do: NewEventForm.acknowledgement(interaction, ModeChoice.mode(button_id.action))
end
