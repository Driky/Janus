defmodule Bot.Discord.Infrastructure.SetPlaceSubmission do
  @moduledoc """
  The handler of a submitted Set place form (`set_place:<event_id>`, see
  `Bot.Discord.Domain.PlaceForm`), which the setup card's Set place button
  opens. The form was opened from the setup card, so the submission is
  acknowledged with a deferred update (type 6) of that card. Once the
  interaction handling resolved the acting Person, it asks the server to
  set the place for that Person (the port's `set_place`,
  `PUT /api/events/{id}/place`, `setPlace`): the place as typed, which the
  server trims, or none, which clears it, for a field left empty. Only
  the event's organizers set it, whatever their role in its Discord
  server, so no Discord server context goes with it. It then redraws the
  setup card from the event the server answered, which shows the place;
  an event picking a date, answered without its date poll, is read again
  for the card first (`SetupCardChange.with_date_poll/2`), and when that
  read fails the member is told the place is set and to refresh the card.
  The server records `PlaceSet`, from which the bot redraws the status
  card (`Bot.Discord.Infrastructure.PlaceSetHandler`).

  When the place was not set, the card stays as it was and a private
  message beside it says why (`Bot.Discord.Domain.PlaceForm.failure/1`),
  the interaction ending refused with the reason: no event the Person
  may see (`:not_found`), a Person who does not organize it
  (`:not_an_organizer`), an event that took place (`:already_took_place`)
  or is cancelled (`:already_cancelled`), a place over the server's bound
  (`:place_too_long`), the server unreachable or failing, or the Person
  not resolved (`:unavailable`), the server refusing (`:rejected`), or a
  crash in the bot (`:crashed`, logged without its arguments). A crash
  drawing the card once the place is set says the place is set and to
  refresh the card. Submitting the same place again is safe: the server
  answers the place an event already has with the event as it stores it.
  This handler never logs what the member typed (the server port's
  `set_place/2` says what its implementation's warning holds). An answer
  Discord refuses, or whose call crashes, is logged.
  """

  @behaviour Bot.Discord.Infrastructure.ModalHandler

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.PlaceForm
  alias Bot.Discord.Infrastructure.SetupCardChange

  @impl Bot.Discord.Infrastructure.ModalHandler
  def acknowledgement(_interaction, _form_id), do: {:answer_later, %{type: 6}}

  @impl Bot.Discord.Infrastructure.ModalHandler
  def handle(interaction, form_id, {:resolved, _member, person}) do
    event_id = ButtonId.event_id(form_id)

    # The form is read inside the change's guarded step, so a crash
    # reading it is answered and logged without what the member typed.
    make = fn person_id ->
      place = PlaceForm.read(SetupCardChange.submitted(interaction))

      # An event picking a date is answered without its date poll, which
      # its card shows: it is read again for the card.
      with {:ok, event} <- server().set_place(event_id, %{person_id: person_id, place: place}),
           do: SetupCardChange.with_date_poll(event, person_id)
    end

    SetupCardChange.make(interaction, person.person_id, Map.put(change(), :make, make))
  end

  # Without the Person, the place cannot be set for them; the server
  # client and ActingPerson logged why. An unresolved Person is the
  # server's failure, and `:error` a crash of the resolution in the bot.
  def handle(interaction, _form_id, {:unresolved, _member}),
    do: SetupCardChange.not_made(interaction, change(), :unavailable)

  def handle(interaction, _form_id, :error),
    do: SetupCardChange.not_made(interaction, change(), :crashed)

  # What the place change says, apart from how it is made.
  defp change,
    do: %{
      what: "place",
      doing: "setting the place",
      done: "set",
      failure: &PlaceForm.failure/1,
      card_not_redrawn: PlaceForm.card_not_redrawn()
    }

  defp server, do: Application.fetch_env!(:bot, :server)
end
