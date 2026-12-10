defmodule Bot.Discord.Infrastructure.RefreshSetupCardButton do
  @moduledoc """
  The handler of the Refresh button on a setup card
  (`refresh_setup_card:<event_id>`, see `Bot.Discord.Domain.SetupCard`). A
  private card is a snapshot, so a click reads the event again, for the
  Person who clicked (`Bot.Discord.Infrastructure.SetupCardEvent`, which
  first draws the whole forum post of a published event, recorded or not:
  the repair path of a post the `EventPublished` handler could not draw,
  and of a recorded post left wrong, a duplicate left in its forum or a
  status card redraw that failed or was lost), and redraws the card in
  place: the click is acknowledged with a deferred update (type 6) of the
  message the button sits on, before that work, so a draw of a few
  seconds fits.
  """

  @behaviour Bot.Discord.Infrastructure.ButtonHandler

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.SetupCard
  alias Bot.Discord.Infrastructure.Crash
  alias Bot.Discord.Infrastructure.DiscordCall
  alias Bot.Discord.Infrastructure.SetupCardEvent
  alias Bot.Discord.Infrastructure.SetupCardMessage

  require Logger

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def acknowledgement(_interaction, _button_id), do: {:answer_later, %{type: 6}}

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def handle(interaction, button_id, {:resolved, _member, person}) do
    case redrawn(interaction, ButtonId.event_id(button_id), person) do
      {:ok, edit} ->
        edit_card(interaction, edit, :done)

      # No event the Person may see: the card says so, with nothing left
      # to click.
      {:error, :not_found} ->
        edit_card(
          interaction,
          %{content: SetupCard.no_longer_available(), embeds: [], components: []},
          {:refused, :not_found}
        )

      {:error, reason} when reason in [:unavailable, :rejected, :crashed] ->
        say_not_refreshed(interaction, reason)
    end
  end

  # Without the Person, the event cannot be read for them; the server
  # client and ActingPerson logged why. An unresolved Person is the
  # server's failure, and `:error` a crash of the resolution in the bot.
  def handle(interaction, _button_id, {:unresolved, _member}),
    do: say_not_refreshed(interaction, :unavailable)

  def handle(interaction, _button_id, :error),
    do: say_not_refreshed(interaction, :crashed)

  # Reading the event and drawing its card are the risky steps: a crash of
  # either leaves the card as it was, with a private notice.
  defp redrawn(interaction, event_id, person) do
    with {:ok, event} <- SetupCardEvent.read(event_id, person),
         do: {:ok, event |> SetupCard.card(DateTime.utc_now()) |> SetupCardMessage.edit()}
  catch
    kind, reason ->
      crash = Crash.format_without_arguments(kind, reason, __STACKTRACE__)

      Logger.error(
        "Refreshing the setup card of the button interaction #{interaction.id} crashed: #{crash}"
      )

      {:error, :crashed}
  end

  # The card stays as it was, still true as of its last refresh: a private
  # message beside it says the refresh failed. Editing the card instead
  # would drop the event it shows for an error.
  defp say_not_refreshed(interaction, reason) do
    message = %{content: SetupCard.refresh_failure(reason), flags: 64}

    # Nostrum answers {:ok} when it does not wait for the created message.
    case DiscordCall.guarded(fn ->
           discord_api().create_followup_message(interaction, message)
         end) do
      {:ok} ->
        {:refused, reason}

      {:ok, _message} ->
        {:refused, reason}

      {:error, why} ->
        Logger.error(
          "Could not say that the setup card of the button interaction #{interaction.id} " <>
            "was not refreshed: #{inspect(why)}"
        )

        {:answer_failed, {:refused, reason}}

      {:crashed, crash} ->
        Logger.error(
          "The call to Discord that says the setup card of the button interaction " <>
            "#{interaction.id} was not refreshed crashed, so whether Discord got it is unknown: " <>
            crash
        )

        {:answer_unknown, {:refused, reason}}
    end
  end

  # The click is a new interaction, so Discord lets the bot edit the card
  # for 15 minutes from now, however old the card is.
  defp edit_card(interaction, edit, answer) do
    case DiscordCall.guarded(fn -> discord_api().edit_interaction_response(interaction, edit) end) do
      {:ok, _message} ->
        answer

      {:error, why} ->
        Logger.error(
          "Could not refresh the setup card of the button interaction #{interaction.id}: " <>
            inspect(why)
        )

        {:answer_failed, answer}

      {:crashed, crash} ->
        Logger.error(
          "The call to Discord that refreshes the setup card of the button interaction " <>
            "#{interaction.id} crashed, so whether Discord got it is unknown: #{crash}"
        )

        {:answer_unknown, answer}
    end
  end

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end
