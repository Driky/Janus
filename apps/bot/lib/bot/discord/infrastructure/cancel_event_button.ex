defmodule Bot.Discord.Infrastructure.CancelEventButton do
  @moduledoc """
  The handler of the Cancel event button on a setup card
  (`cancel_event:<event_id>`, see `Bot.Discord.Domain.SetupCard`).
  Cancelling is public and cannot be undone, so a click cancels nothing:
  it is acknowledged with a deferred private reply (type 5, flag 64), then
  reads the event for the Person who clicked and edits the reply into the
  confirmation (`Bot.Discord.Domain.SetupCard.cancel_confirmation/1`),
  which names the event and carries Yes, cancel it, which cancels it
  (`Bot.Discord.Infrastructure.ConfirmCancelEventButton`), and Keep it
  (`Bot.Discord.Infrastructure.KeepEventButton`).

  The reply says instead that the event is no longer available when
  there is no event the Person may see, and why nothing can be confirmed
  (`Bot.Discord.Domain.SetupCard.cancel_failure/1`) when the event read
  can no longer be cancelled, which a setup card drawn before it moved on
  still offers (`Bot.Discord.Domain.SetupCard.cancellable/1`): it is
  cancelled already (`:already_cancelled`), or took place, is settling up
  or done (`:already_took_place`); when the server could
  not be reached or failed or the Person could not be resolved
  (`:unavailable`), the server refused (`:rejected`), or the bot crashed
  reading the event or drawing the confirmation (`:crashed`, logged
  without its arguments). Clicking again is safe: the click only reads.
  A reply Discord refuses, or whose call crashes, is logged.
  """

  @behaviour Bot.Discord.Infrastructure.ButtonHandler

  alias Bot.Discord.Application.ReadEvent
  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.SetupCard
  alias Bot.Discord.Infrastructure.ButtonRow
  alias Bot.Discord.Infrastructure.CommandHandler
  alias Bot.Discord.Infrastructure.Crash
  alias Bot.Discord.Infrastructure.DiscordCall

  require Logger

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def acknowledgement(_interaction, _button_id),
    do: {:answer_later, CommandHandler.deferred_private_response()}

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def handle(interaction, button_id, {:resolved, _member, person}) do
    case confirmation(interaction, ButtonId.event_id(button_id), person) do
      {:ok, edit} ->
        edit_reply(interaction, edit, :done)

      # A draft the Person no longer organizes, or an event gone.
      {:error, :not_found} ->
        edit_reply(
          interaction,
          %{content: SetupCard.no_longer_available()},
          {:refused, :not_found}
        )

      {:error, reason}
      when reason in [:already_cancelled, :already_took_place, :unavailable, :rejected, :crashed] ->
        say_not_cancelled(interaction, reason)
    end
  end

  # Without the Person, the event cannot be read for them; the server
  # client and ActingPerson logged why. An unresolved Person is the
  # server's failure, and `:error` a crash of the resolution in the bot.
  def handle(interaction, _button_id, {:unresolved, _member}),
    do: say_not_cancelled(interaction, :unavailable)

  def handle(interaction, _button_id, :error), do: say_not_cancelled(interaction, :crashed)

  # Reading the event and drawing the confirmation are the risky steps: a
  # crash of either still gets the member an answer, and is logged
  # without the arguments its stack frames carry.
  defp confirmation(interaction, event_id, person) do
    with {:ok, event} <- ReadEvent.run(server(), event_id, person),
         :ok <- SetupCard.cancellable(event) do
      confirmation = SetupCard.cancel_confirmation(event)

      {:ok,
       %{content: confirmation.content, components: ButtonRow.components(confirmation.controls)}}
    end
  catch
    kind, reason ->
      crash = Crash.format_without_arguments(kind, reason, __STACKTRACE__)

      Logger.error(
        "Asking to confirm the cancel of the button interaction #{interaction.id} " <>
          "crashed: #{crash}"
      )

      {:error, :crashed}
  end

  defp say_not_cancelled(interaction, reason),
    do:
      edit_reply(
        interaction,
        %{content: SetupCard.cancel_failure(reason)},
        {:refused, reason}
      )

  defp edit_reply(interaction, edit, answer) do
    case DiscordCall.guarded(fn -> discord_api().edit_interaction_response(interaction, edit) end) do
      {:ok, _message} ->
        answer

      {:error, why} ->
        Logger.error(
          "Could not edit the private reply of the button interaction #{interaction.id} " <>
            "that asks to confirm a cancel: #{inspect(why)}"
        )

        {:answer_failed, answer}

      {:crashed, crash} ->
        Logger.error(
          "The call to Discord that edits the private reply of the button interaction " <>
            "#{interaction.id} that asks to confirm a cancel crashed, so whether Discord got " <>
            "it is unknown: " <> crash
        )

        {:answer_unknown, answer}
    end
  end

  defp server, do: Application.fetch_env!(:bot, :server)

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end
