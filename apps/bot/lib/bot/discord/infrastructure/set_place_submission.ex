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
  setup card from the event the server answered, which shows the place.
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
  alias Bot.Discord.Domain.SetupCard
  alias Bot.Discord.Infrastructure.Crash
  alias Bot.Discord.Infrastructure.DiscordCall
  alias Bot.Discord.Infrastructure.SetupCardMessage

  require Logger

  @impl Bot.Discord.Infrastructure.ModalHandler
  def acknowledgement(_interaction, _form_id), do: {:answer_later, %{type: 6}}

  @impl Bot.Discord.Infrastructure.ModalHandler
  def handle(interaction, form_id, {:resolved, _member, person}) do
    request = %{person_id: person.person_id, place: PlaceForm.read(submitted(interaction))}

    case set_place(interaction, ButtonId.event_id(form_id), request) do
      {:ok, event} ->
        case card(interaction, event) do
          {:ok, edit} -> redraw_card(interaction, edit, :done)
          :crashed -> say(interaction, PlaceForm.card_not_redrawn(), "is set", :done)
        end

      {:error, reason} ->
        say_not_set(interaction, reason)
    end
  end

  # Without the Person, the place cannot be set for them; the server
  # client and ActingPerson logged why. An unresolved Person is the
  # server's failure, and `:error` a crash of the resolution in the bot.
  def handle(interaction, _form_id, {:unresolved, _member}),
    do: say_not_set(interaction, :unavailable)

  def handle(interaction, _form_id, :error), do: say_not_set(interaction, :crashed)

  # Drawing the card is a risky step too, apart from setting the place:
  # once the server set it, a crash drawing the card must not say the
  # place was not set.
  defp card(interaction, event) do
    {:ok, event |> SetupCard.card(DateTime.utc_now()) |> SetupCardMessage.edit()}
  catch
    kind, reason ->
      crash = Crash.format_without_arguments(kind, reason, __STACKTRACE__)

      Logger.error(
        "Drawing the setup card of event #{event.event_id}, whose place the form submission " <>
          "#{interaction.id} set, crashed: #{crash}"
      )

      :crashed
  end

  # Setting the place is a risky step: a crash still gets the member an
  # answer, and is logged without the arguments its stack frames carry,
  # which hold what the member typed.
  defp set_place(interaction, event_id, request) do
    server().set_place(event_id, request)
  catch
    kind, reason ->
      crash = Crash.format_without_arguments(kind, reason, __STACKTRACE__)

      Logger.error(
        "Setting the place of the event of the form submission #{interaction.id} crashed: " <>
          crash
      )

      {:error, :crashed}
  end

  # The card stays as it was, still true as of its last draw: a private
  # message beside it says why the place was not set. Editing the card
  # instead would drop the event it shows for an error.
  defp say_not_set(interaction, reason),
    do: say(interaction, PlaceForm.failure(reason), "was not set", {:refused, reason})

  # `how` says how the place went, for the log.
  defp say(interaction, content, how, answer) do
    message = %{content: content, flags: 64}

    # Nostrum answers {:ok} when it does not wait for the created message.
    case DiscordCall.guarded(fn ->
           discord_api().create_followup_message(interaction, message)
         end) do
      {:ok} ->
        answer

      {:ok, _message} ->
        answer

      {:error, why} ->
        Logger.error(
          "Could not say that the place of the form submission #{interaction.id} " <>
            "#{how}: #{inspect(why)}"
        )

        {:answer_failed, answer}

      {:crashed, crash} ->
        Logger.error(
          "The call to Discord that says the place of the form submission " <>
            "#{interaction.id} #{how} crashed, so whether Discord got it is unknown: " <>
            crash
        )

        {:answer_unknown, answer}
    end
  end

  # The submission is a new interaction, so Discord lets the bot edit the
  # card the form was opened from for 15 minutes from now.
  defp redraw_card(interaction, edit, answer) do
    case DiscordCall.guarded(fn -> discord_api().edit_interaction_response(interaction, edit) end) do
      {:ok, _message} ->
        answer

      {:error, why} ->
        Logger.error(
          "Could not redraw the setup card of the form submission #{interaction.id} " <>
            "after setting the place: #{inspect(why)}"
        )

        {:answer_failed, answer}

      {:crashed, crash} ->
        Logger.error(
          "The call to Discord that redraws the setup card of the form submission " <>
            "#{interaction.id} after setting the place crashed, so whether Discord got it " <>
            "is unknown: " <> crash
        )

        {:answer_unknown, answer}
    end
  end

  # What the member typed, by each text input's custom ID: Discord hands a
  # form back as action rows of one text input each.
  defp submitted(interaction) do
    for row <- interaction.data.components || [],
        input <- row.components || [],
        into: %{},
        do: {input.custom_id, input.value || ""}
  end

  defp server, do: Application.fetch_env!(:bot, :server)

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end
