defmodule Bot.Discord.Infrastructure.NewEventButton do
  @moduledoc """
  The handler of the New event button on the Start here post, and of the
  Try again button on the reply to a New event submission that drafted no
  event: it opens the New event form
  (`Bot.Discord.Infrastructure.NewEventForm`), under the custom ID
  `draft_event`. A refused Draft again submission's Try again is the Draft
  again button instead (`Bot.Discord.Infrastructure.DraftAgainButton`).

  Discord opens a form only as the click's first answer, within its 3
  seconds, so the acknowledgement is the form, prefilled with the time
  zone the server suggests for the member when it suggests one in time.
  The interaction handling still resolves the acting Person after the
  acknowledgement, leaving this handler nothing to do: the form is the
  whole answer, and the click ends `:done`.
  """

  @behaviour Bot.Discord.Infrastructure.ButtonHandler

  alias Bot.Discord.Infrastructure.NewEventForm

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def acknowledgement(interaction, _button_id),
    do: {:answered, NewEventForm.response(interaction), :done}
end
