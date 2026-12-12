defmodule Bot.Discord.Infrastructure.RescheduleSubmission do
  @moduledoc """
  The handler of a submitted Reschedule form (`reschedule:<event_id>`, see
  `Bot.Discord.Domain.DateForm.reschedule_form/2`), which the setup card's
  Reschedule button opens: the Set date form's fields, answered as a Set
  date submission is (`Bot.Discord.Infrastructure.SetDateSubmission`),
  through the same change of the setup card
  (`Bot.Discord.Infrastructure.SetupCardChange`). Once the interaction
  handling resolved the acting Person, it asks the server to reschedule
  the event for that Person (the port's `reschedule_event`,
  `POST /api/events/{id}/reschedule`, `rescheduleEvent`), then redraws the
  setup card from the event the server answered, with its new date. The
  server records `EventRescheduled`, from which the bot draws the event's
  post with the new date and asks everyone Interested to confirm again
  (`Bot.Discord.Infrastructure.EventRescheduledHandler`).

  When the event was not rescheduled, the card stays as it was and a
  private message beside it says why
  (`Bot.Discord.Domain.DateForm.reschedule_failure/1`), the interaction
  ending refused with the reason, as for Set date, but for an event whose
  date is not set yet (`:not_scheduled`), which is told to use Set date.
  The date the event already has is no refusal: the server answers the
  event as it is, and the card is redrawn from it.
  """

  @behaviour Bot.Discord.Infrastructure.ModalHandler

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.DateForm
  alias Bot.Discord.Infrastructure.SetupCardChange

  @impl Bot.Discord.Infrastructure.ModalHandler
  def acknowledgement(_interaction, _form_id), do: {:answer_later, %{type: 6}}

  @impl Bot.Discord.Infrastructure.ModalHandler
  def handle(interaction, form_id, {:resolved, _member, person}) do
    event_id = ButtonId.event_id(form_id)

    # The form is read inside the change's guarded step, so a crash
    # reading it is answered and logged without what the member typed.
    # What the bot cannot read never reaches the server.
    make = fn person_id ->
      with {:ok, schedule} <- DateForm.read(SetupCardChange.submitted(interaction)),
           do: server().reschedule_event(event_id, %{person_id: person_id, schedule: schedule})
    end

    SetupCardChange.make(interaction, person.person_id, Map.put(change(), :make, make))
  end

  # Without the Person, the event cannot be rescheduled for them; the server
  # client and ActingPerson logged why. An unresolved Person is the
  # server's failure, and `:error` a crash of the resolution in the bot.
  def handle(interaction, _form_id, {:unresolved, _member}),
    do: SetupCardChange.not_made(interaction, change(), :unavailable)

  def handle(interaction, _form_id, :error),
    do: SetupCardChange.not_made(interaction, change(), :crashed)

  # What the reschedule says, apart from how it is made.
  defp change,
    do: %{
      what: "date",
      doing: "rescheduling",
      done: "moved",
      failure: &DateForm.reschedule_failure/1,
      card_not_redrawn: DateForm.reschedule_card_not_redrawn()
    }

  defp server, do: Application.fetch_env!(:bot, :server)
end
