defmodule Bot.Discord.Infrastructure.SetDateSubmission do
  @moduledoc """
  The handler of a submitted Set date form (`set_date:<event_id>`, see
  `Bot.Discord.Domain.DateForm`), which the setup card's Set date button
  opens. The form was opened from the setup card, so the submission is
  acknowledged with a deferred update (type 6) of that card. Once the
  interaction handling resolved the acting Person, it asks the server to
  set the date for that Person (the port's `set_date`,
  `PUT /api/events/{id}/date`, `setDate`), then redraws the setup card from
  the event the server answered, scheduled with its date fixed (see
  `Bot.Discord.Infrastructure.SetupCardChange`). The server records
  `EventScheduled`, from which the bot draws the event's post and asks
  everyone interested to confirm
  (`Bot.Discord.Infrastructure.EventScheduledHandler`).

  When the date was not set, the card stays as it was and a private
  message beside it says why (`Bot.Discord.Domain.DateForm.failure/1`),
  the interaction ending refused with the reason: what the bot cannot read
  (a start or a duration it cannot read, a duration or time zone missing),
  which never reaches the server; no event the Person may see
  (`:not_found`); a Person who does not organize it
  (`:not_an_organizer`); a draft (`:not_published`); an event scheduled
  already (`:already_scheduled`), which a second submission of the same
  form meets too; one that took place (`:already_took_place`) or is
  cancelled (`:already_cancelled`); a zone the server does not know
  (`:unknown_time_zone`); a start it refuses, past or skipped by the
  zone's clocks, in its words (`{:refused_start, why}`); the server
  unreachable or failing, or the Person not resolved (`:unavailable`); the
  server refusing (`:rejected`); or a crash in the bot (`:crashed`,
  logged without its arguments). A crash drawing the card once the date
  is set says the date is set and to refresh the card.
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
           do: server().set_date(event_id, %{person_id: person_id, schedule: schedule})
    end

    SetupCardChange.make(interaction, person.person_id, Map.put(change(), :make, make))
  end

  # Without the Person, the date cannot be set for them; the server
  # client and ActingPerson logged why. An unresolved Person is the
  # server's failure, and `:error` a crash of the resolution in the bot.
  def handle(interaction, _form_id, {:unresolved, _member}),
    do: SetupCardChange.not_made(interaction, change(), :unavailable)

  def handle(interaction, _form_id, :error),
    do: SetupCardChange.not_made(interaction, change(), :crashed)

  # What the date change says, apart from how it is made.
  defp change,
    do: %{
      what: "date",
      doing: "setting the date",
      done: "set",
      failure: &DateForm.failure/1,
      card_not_redrawn: DateForm.card_not_redrawn()
    }

  defp server, do: Application.fetch_env!(:bot, :server)
end
