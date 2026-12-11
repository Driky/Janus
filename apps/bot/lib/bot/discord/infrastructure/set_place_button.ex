defmodule Bot.Discord.Infrastructure.SetPlaceButton do
  @moduledoc """
  The handler of the Set place button on a setup card
  (`set_place:<event_id>`, see `Bot.Discord.Domain.SetupCard`). A click
  is acknowledged with the Set place form itself (interaction response
  type 9, `Bot.Discord.Domain.PlaceForm`), tied to the event, since
  Discord opens a form only as an interaction's first answer. It reads
  nothing first: the setup card the button sits on shows the place, and
  the server checks the submission
  (`Bot.Discord.Infrastructure.SetPlaceSubmission`), so the form opens for
  whoever clicks, as Cancel event's confirmation does. The form is the
  click's whole answer: the Person is still resolved, and the click ends
  there.
  """

  @behaviour Bot.Discord.Infrastructure.ButtonHandler

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.PlaceForm
  alias Bot.Discord.Infrastructure.DraftEventModal

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def acknowledgement(_interaction, button_id) do
    form = button_id |> ButtonId.event_id() |> PlaceForm.form() |> DraftEventModal.response()
    {:answered, form, :done}
  end
end
