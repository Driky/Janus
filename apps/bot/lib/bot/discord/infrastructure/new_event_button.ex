defmodule Bot.Discord.Infrastructure.NewEventButton do
  @moduledoc """
  The handler of the New event button on the Start here post: it answers
  with the choice of the new event's mode
  (`Bot.Discord.Infrastructure.NewEventForm.mode_choice/1`), privately,
  whose buttons open the form of each mode
  (`Bot.Discord.Infrastructure.ModeButton`).

  The choice is the click's first answer, within Discord's 3 seconds,
  and the click ends `:done`; or, when the server says the Discord server
  has no forum channel, the answer is a private message saying a Discord
  server admin must run `/setup` first, and the click ends refused. The
  interaction handling still resolves the acting Person after the
  acknowledgement, leaving this handler nothing to do: the
  acknowledgement is the whole answer.
  """

  @behaviour Bot.Discord.Infrastructure.ButtonHandler

  alias Bot.Discord.Infrastructure.NewEventForm

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def acknowledgement(interaction, _button_id),
    do: NewEventForm.mode_choice(interaction)
end
