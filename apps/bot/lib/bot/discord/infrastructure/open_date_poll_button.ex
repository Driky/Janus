defmodule Bot.Discord.Infrastructure.OpenDatePollButton do
  @moduledoc """
  The handler of the Open date poll button on the setup card of an event
  gauging interest (`open_date_poll:<event_id>`, see
  `Bot.Discord.Domain.SetupCard`), and of the Try again button under a
  refused submission of its form, the same button
  (`Bot.Discord.Domain.DatePollForm.failure_controls/2`). A click is
  acknowledged with the Open date poll form itself (interaction response
  type 9, `Bot.Discord.Infrastructure.DatePollModal`), tied to the event,
  since Discord opens a form only as an interaction's first answer,
  within its 3 seconds.

  The form is prefilled as the Set date form is
  (`Bot.Discord.Infrastructure.DatePrefill`): the event's tentative date
  is the first line of its date options, with its duration and time
  zone, and an event with no date gets the zone the server suggests for
  the member. A read that fails leaves what it would prefill empty: the
  server checks the submission
  (`Bot.Discord.Infrastructure.OpenDatePollSubmission`) whatever the form
  held, so a card drawn before the event stopped gauging interest still
  opens the form, and its submission is refused. The form is the click's
  whole answer: the click ends `:done`.
  """

  @behaviour Bot.Discord.Infrastructure.ButtonHandler

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.DatePollForm
  alias Bot.Discord.Infrastructure.DatePollModal
  alias Bot.Discord.Infrastructure.DatePrefill

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def acknowledgement(interaction, button_id) do
    event_id = ButtonId.event_id(button_id)
    prefill = DatePrefill.read(interaction, event_id, "Open date poll")

    form =
      event_id
      |> DatePollForm.form(prefill)
      |> DatePollModal.response()

    {:answered, form, :done}
  end
end
