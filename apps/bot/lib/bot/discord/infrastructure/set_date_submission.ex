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
  """

  @behaviour Bot.Discord.Infrastructure.ModalHandler

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.DateForm
  alias Bot.Discord.Infrastructure.SetupCardChange

  @impl Bot.Discord.Infrastructure.ModalHandler
  def acknowledgement(_interaction, _form_id), do: {:answer_later, %{type: 6}}

  @impl Bot.Discord.Infrastructure.ModalHandler
  def handle(interaction, form_id, {:resolved, _member, person}) do
    case DateForm.read(SetupCardChange.submitted(interaction)) do
      {:ok, schedule} ->
        event_id = ButtonId.event_id(form_id)

        make = fn person_id ->
          server().set_date(event_id, %{person_id: person_id, schedule: schedule})
        end

        SetupCardChange.make(interaction, person.person_id, Map.put(change(), :make, make))

      # What the bot cannot read never reaches the server.
      {:error, reason} ->
        SetupCardChange.not_made(interaction, change(), reason)
    end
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
      failure: &DateForm.failure/1,
      card_not_redrawn: DateForm.card_not_redrawn()
    }

  defp server, do: Application.fetch_env!(:bot, :server)
end
