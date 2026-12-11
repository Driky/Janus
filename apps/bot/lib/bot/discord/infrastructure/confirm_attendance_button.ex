defmodule Bot.Discord.Infrastructure.ConfirmAttendanceButton do
  @moduledoc """
  The handler of the Going button on an event's status card
  (`confirm_attendance:<event_id>`, see `Bot.Discord.Domain.StatusCard`).
  """

  @behaviour Bot.Discord.Infrastructure.ButtonHandler

  alias Bot.Discord.Domain.AttendanceReply
  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Infrastructure.CommandHandler
  alias Bot.Discord.Infrastructure.Crash
  alias Bot.Discord.Infrastructure.DiscordCall

  require Logger

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def acknowledgement(_interaction, _button_id),
    do: {:answer_later, CommandHandler.deferred_private_response()}

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def handle(interaction, button_id, {:resolved, _member, person}) do
    case confirmed(interaction, ButtonId.event_id(button_id), person) do
      :ok ->
        edit_reply(interaction, AttendanceReply.going(), :done)

      {:error, :not_found} ->
        edit_reply(interaction, AttendanceReply.no_longer_available(), {:refused, :not_found})

      {:error, :not_published} ->
        edit_reply(interaction, AttendanceReply.not_published(), {:refused, :not_published})

      {:error, :no_longer_open} ->
        edit_reply(interaction, AttendanceReply.no_longer_open(), {:refused, :no_longer_open})

      {:error, :not_scheduled} ->
        edit_reply(interaction, AttendanceReply.not_scheduled(), {:refused, :not_scheduled})

      {:error, :not_on_roster} ->
        edit_reply(interaction, AttendanceReply.not_on_roster(), {:refused, :not_on_roster})

      {:error, :rejected} ->
        edit_reply(interaction, AttendanceReply.not_recorded(), {:refused, :rejected})

      {:error, reason} when reason in [:unavailable, :crashed] ->
        edit_reply(interaction, AttendanceReply.not_confirmed(), {:refused, reason})
    end
  end

  # Without the Person, no attendance can be recorded for them; the server
  # client and ActingPerson logged why. An unresolved Person is the
  # server's failure, and `:error` a crash of the resolution in the bot.
  def handle(interaction, _button_id, {:unresolved, _member}),
    do: edit_reply(interaction, AttendanceReply.not_confirmed(), {:refused, :unavailable})

  def handle(interaction, _button_id, :error),
    do: edit_reply(interaction, AttendanceReply.not_confirmed(), {:refused, :crashed})

  # A crash of the confirmation still gets the member an answer, and is
  # logged without the arguments its stack frames carry.
  defp confirmed(interaction, event_id, person) do
    server().confirm_attendance(event_id, person.person_id)
  catch
    kind, reason ->
      crash = Crash.format_without_arguments(kind, reason, __STACKTRACE__)

      Logger.error(
        "Confirming attendance from the button interaction #{interaction.id} crashed: #{crash}"
      )

      {:error, :crashed}
  end

  defp edit_reply(interaction, content, answer) do
    case DiscordCall.guarded(fn ->
           discord_api().edit_interaction_response(interaction, %{content: content})
         end) do
      {:ok, _message} ->
        answer

      {:error, why} ->
        Logger.error(
          "Could not edit the private reply of the button interaction #{interaction.id} " <>
            "after confirming attendance: #{inspect(why)}"
        )

        {:answer_failed, answer}

      {:crashed, crash} ->
        Logger.error(
          "The call to Discord that edits the private reply of the button interaction " <>
            "#{interaction.id} after confirming attendance crashed, so whether Discord got it " <>
            "is unknown: " <> crash
        )

        {:answer_unknown, answer}
    end
  end

  defp server, do: Application.fetch_env!(:bot, :server)

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end
