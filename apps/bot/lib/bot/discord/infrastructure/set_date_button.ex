defmodule Bot.Discord.Infrastructure.SetDateButton do
  @moduledoc """
  The handler of the Set date button on a setup card
  (`set_date:<event_id>`, see `Bot.Discord.Domain.SetupCard`), and of the
  Reschedule button that takes its place on a scheduled event's
  (`reschedule:<event_id>`), which opens the Reschedule form, the same
  fields prefilled the same way, with the event's current date
  (`Bot.Discord.Domain.DateForm.reschedule_form/2`), its warnings naming
  that form. A click is acknowledged with the Set date form itself (interaction response type 9,
  `Bot.Discord.Domain.DateForm`), tied to the event, since Discord opens a
  form only as an interaction's first answer, within its 3 seconds.

  The form is prefilled with the event's tentative date, or, for an event
  with no date, with the zone the server suggests for the member, read
  before the form is sent, within those 3 seconds, and left empty when a
  read fails (`Bot.Discord.Infrastructure.DatePrefill`): the server
  checks the submission (`Bot.Discord.Infrastructure.SetDateSubmission`)
  whatever the form held. The form is the click's whole answer: the click
  ends `:done`.
  """

  @behaviour Bot.Discord.Infrastructure.ButtonHandler

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.DateForm
  alias Bot.Discord.Domain.SetupCard
  alias Bot.Discord.Infrastructure.DatePrefill
  alias Bot.Discord.Infrastructure.DraftEventModal

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def acknowledgement(interaction, button_id) do
    event_id = ButtonId.event_id(button_id)
    reschedule? = ButtonId.action(button_id) == SetupCard.reschedule_action()
    prefill = DatePrefill.read(interaction, event_id, title(reschedule?))

    form =
      reschedule?
      |> form(event_id, prefill)
      |> DraftEventModal.response()

    {:answered, form, :done}
  end

  # The form the button opens: Set date's, or Reschedule's, which shares
  # its fields under its own action.
  defp form(true = _reschedule?, event_id, prefill),
    do: DateForm.reschedule_form(event_id, prefill)

  defp form(false = _reschedule?, event_id, prefill), do: DateForm.form(event_id, prefill)

  defp title(true = _reschedule?), do: "Reschedule"
  defp title(false = _reschedule?), do: "Set date"
end
