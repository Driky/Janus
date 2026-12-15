defmodule Bot.Discord.Infrastructure.PickDateSelect do
  @moduledoc """
  The handler of the dropdown of date options a click on Pick date is
  answered with (`pick_date_option:<event_id>`, see
  `Bot.Discord.Domain.PickDateChoice`), whose option picked carries the
  date option's ID. Once the interaction handling resolved the acting
  Person, it asks the server to pick that option as the event's date for
  that Person (the port's `pick_date`,
  `POST /api/events/{id}/date-poll/pick`, `pickDate`), which answers the
  event, scheduled, then draws its setup card from it in place of the
  dropdown (see `Bot.Discord.Infrastructure.SetupCardChange`): the pick's
  interaction edits the dropdown's own message only, so the setup card
  Pick date was clicked on stays as it was drawn, and the server refuses
  what it still offers. Only the event's organizers pick, whatever their
  role in its Discord server, so no Discord server context goes with it.
  The server records `EventScheduled`, from which the bot draws the
  event's post and asks everyone Interested to confirm
  (`Bot.Discord.Infrastructure.EventScheduledHandler`).

  The pick is acknowledged with an update of the dropdown's message (type
  7) that draws it again as Discord handed it back
  (`Bot.Discord.Infrastructure.MessageAsReceived`), so the same option can
  be picked again after a refusal.

  When the date is picked but the card could not be drawn, a private
  message says so and to refresh the setup card, and the interaction ends
  done. When it is not known to be picked, the dropdown stays as it was
  and a private message beside it says why
  (`Bot.Discord.Domain.PickDateReply.not_picked/1`), the interaction
  ending refused with the reason: the server's, the Person not resolved
  (`:unavailable`), or a crash in the bot (`:crashed`, logged without its
  arguments).
  """

  @behaviour Bot.Discord.Infrastructure.SelectHandler

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.PickDateReply
  alias Bot.Discord.Infrastructure.MessageAsReceived
  alias Bot.Discord.Infrastructure.SetupCardChange

  # Discord's interaction response that updates the message a component
  # sits on.
  @update_message 7

  @impl Bot.Discord.Infrastructure.SelectHandler
  def acknowledgement(interaction, _button_id),
    do:
      {:answer_later, %{type: @update_message, data: MessageAsReceived.data(interaction.message)}}

  @impl Bot.Discord.Infrastructure.SelectHandler
  def handle(interaction, button_id, {:resolved, _member, person}) do
    # The dropdown takes exactly one option.
    make = fn person_id ->
      [option_id] = interaction.data.values
      server().pick_date(ButtonId.event_id(button_id), option_id, person_id)
    end

    SetupCardChange.make(interaction, person.person_id, Map.put(change(), :make, make))
  end

  # Without the Person, no date can be picked for them; the server client
  # and ActingPerson logged why. An unresolved Person is the server's
  # failure, and `:error` a crash of the resolution in the bot.
  def handle(interaction, _button_id, {:unresolved, _member}),
    do: SetupCardChange.not_made(interaction, change(), :unavailable)

  def handle(interaction, _button_id, :error),
    do: SetupCardChange.not_made(interaction, change(), :crashed)

  # What picking the date says, apart from how it is done.
  defp change,
    do: %{
      what: "date",
      doing: "picking the date",
      done: "picked",
      failure: &PickDateReply.not_picked/1,
      card_not_redrawn: PickDateReply.card_not_drawn()
    }

  defp server, do: Application.fetch_env!(:bot, :server)
end
