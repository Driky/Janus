defmodule Bot.Discord.Infrastructure.OpenDatePollButton do
  @moduledoc """
  The handler of the Open date poll button on the setup card of an event
  gauging interest, or picking a date with its poll closed
  (`open_date_poll:<event_id>`, see `Bot.Discord.Domain.SetupCard`), and of the Try again button under a
  refused submission of its form (`open_date_poll_again:<event_id>`, see
  `Bot.Discord.Domain.DatePollForm.failure_controls/2`). A click is
  acknowledged with the Open date poll form itself (interaction response
  type 9, `Bot.Discord.Infrastructure.DatePollModal`), tied to the event,
  since Discord opens a form only as an interaction's first answer,
  within its 3 seconds.

  From Open date poll, the form is prefilled from what the server says of
  the event (`Bot.Discord.Infrastructure.DatePrefill`): its tentative date
  is the first line of the date options, with its duration and time zone;
  an event picking a date gives the duration and time zone of its closed
  date poll, the options left to type; and an event with neither gets the
  zone the server suggests for the member. A read that fails leaves what
  it would prefill empty: the server checks the submission
  (`Bot.Discord.Infrastructure.OpenDatePollSubmission`) whatever the form
  held, so a card drawn before the event's date was set, or another poll
  opened, still opens the form, and its submission is refused.

  From Try again, the form holds what the member entered in the refused
  submission, which the refusal shows: Discord hands the message a button
  is on back with its click, so it is read from there
  (`Bot.Discord.Domain.DatePollForm.form_again/2`), the bot keeping
  nothing and the server read for nothing. A refusal that shows nothing
  entered, as one of a form the bot could not read, opens the form as
  Open date poll does. What comes back is what the member may have
  typed, checked again by the submission as any form's is.

  The form is the click's whole answer: the click ends `:done`.
  """

  @behaviour Bot.Discord.Infrastructure.ButtonHandler

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.DatePollForm
  alias Bot.Discord.Infrastructure.DatePollModal
  alias Bot.Discord.Infrastructure.DatePrefill

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def acknowledgement(interaction, button_id) do
    event_id = ButtonId.event_id(button_id)

    form =
      case entered(interaction, ButtonId.action(button_id)) do
        [] ->
          DatePollForm.form(event_id, DatePrefill.read_for_date_poll(interaction, event_id))

        fields ->
          DatePollForm.form_again(event_id, fields)
      end

    {:answered, DatePollModal.response(form), :done}
  end

  # The fields of what a refusal shows was entered, on the message Try
  # again was clicked on, each with its name and value; none from Open
  # date poll, whose message is the setup card, or on a refusal that
  # shows nothing.
  defp entered(interaction, action) do
    if action == DatePollForm.again_action() do
      for embed <- List.wrap(interaction.message && interaction.message.embeds),
          field <- embed.fields || [],
          is_binary(field.name) and is_binary(field.value),
          do: %{name: field.name, value: field.value}
    else
      []
    end
  end
end
