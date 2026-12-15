defmodule Bot.Discord.Infrastructure.OpenSetupCardButton do
  @moduledoc """
  The handler of the Setup card button on the Overview tab of the personal
  event view (`open_setup_card:<event_id>`, see
  `Bot.Discord.Domain.OverviewTab`), the way back to a setup card that is
  gone: the card is an ephemeral message, lost once dismissed or once
  Discord reloads. A click reads the event as it is now, for the Person
  who clicked, and shows its setup card
  (`Bot.Discord.Domain.SetupCard`), drawn as the card's own Refresh
  redraws it (`Bot.Discord.Infrastructure.SetupCardMessage`), with the
  buttons the event's status offers. The click is acknowledged with a
  deferred private reply (type 5, flag 64), a message of its own, which
  becomes the card, so the Overview tab stays as it was.

  It only reads: unlike the card's Refresh, it draws no forum post
  (`Bot.Discord.Infrastructure.SetupCardEvent`), which the Refresh on the
  card it opens does.

  The reply says instead why there is no card
  (`Bot.Discord.Domain.SetupCard.open_failure/1`), the interaction ending
  refused with the reason: there is no event the Person may see
  (`:not_found`); they are not one of its organizers, as when they no
  longer are since the button was drawn, whatever their role in its
  Discord server (`:not_an_organizer`), which the bot checks itself, on
  the event just read, since the server lets anyone read a published
  event; the server could not be reached or failed, or the
  Person could not be resolved (`:unavailable`); the server refused
  (`:rejected`); or the bot crashed reading the event or drawing the card
  (`:crashed`, logged without its arguments). Clicking again is safe. A
  reply Discord refuses, or whose call crashes, is logged.
  """

  @behaviour Bot.Discord.Infrastructure.ButtonHandler

  alias Bot.Discord.Application.ReadEvent
  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.SetupCard
  alias Bot.Discord.Infrastructure.CommandHandler
  alias Bot.Discord.Infrastructure.Crash
  alias Bot.Discord.Infrastructure.DiscordCall
  alias Bot.Discord.Infrastructure.SetupCardMessage

  require Logger

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def acknowledgement(_interaction, _button_id),
    do: {:answer_later, CommandHandler.deferred_private_response()}

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def handle(interaction, button_id, {:resolved, _member, person}) do
    case card(interaction, ButtonId.event_id(button_id), person) do
      {:ok, edit} -> edit_reply(interaction, edit, :done)
      {:error, reason} -> say_not_opened(interaction, reason)
    end
  end

  # Without the Person, the event cannot be read for them; the server
  # client and ActingPerson logged why. An unresolved Person is the
  # server's failure, and `:error` a crash of the resolution in the bot.
  def handle(interaction, _button_id, {:unresolved, _member}),
    do: say_not_opened(interaction, :unavailable)

  def handle(interaction, _button_id, :error), do: say_not_opened(interaction, :crashed)

  # Reading the event and drawing its card are the risky steps: a crash of
  # either still gets the member an answer, and is logged without the
  # arguments its stack frames carry.
  defp card(interaction, event_id, person) do
    with {:ok, event} <- ReadEvent.run(server(), event_id, person),
         :ok <- organized_by(event, person) do
      {:ok, event |> SetupCard.card(DateTime.utc_now()) |> SetupCardMessage.edit()}
    end
  catch
    kind, reason ->
      crash = Crash.format_without_arguments(kind, reason, __STACKTRACE__)

      Logger.error(
        "Opening the setup card of the button interaction #{interaction.id} crashed: #{crash}"
      )

      {:error, :crashed}
  end

  defp organized_by(event, %{person_id: person_id}),
    do: if(Event.organized_by?(event, person_id), do: :ok, else: {:error, :not_an_organizer})

  defp say_not_opened(interaction, reason),
    do: edit_reply(interaction, %{content: SetupCard.open_failure(reason)}, {:refused, reason})

  defp edit_reply(interaction, edit, answer) do
    case DiscordCall.guarded(fn -> discord_api().edit_interaction_response(interaction, edit) end) do
      {:ok, _message} ->
        answer

      {:error, why} ->
        Logger.error(
          "Could not edit the private reply of the button interaction #{interaction.id} " <>
            "that opens the setup card: #{inspect(why)}"
        )

        {:answer_failed, answer}

      {:crashed, crash} ->
        Logger.error(
          "The call to Discord that edits the private reply of the button interaction " <>
            "#{interaction.id} that opens the setup card crashed, so whether Discord got it " <>
            "is unknown: " <> crash
        )

        {:answer_unknown, answer}
    end
  end

  defp server, do: Application.fetch_env!(:bot, :server)

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end
