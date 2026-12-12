defmodule Bot.Discord.Infrastructure.ConfirmAttendanceButton do
  @moduledoc """
  The handler of the Going button on an event's status card and on its
  confirm request (`confirm_attendance:<event_id>:<schedule_event_version>`,
  see `Bot.Discord.Domain.StatusCard` and
  `Bot.Discord.Domain.ConfirmRequest`), which the card offers while the
  event is scheduled, and the request offers as the card does, both drawn
  for the date the event had then, its number in the custom ID. A click
  asks the server to confirm the attendance of the Person who clicked,
  which makes them, a participant on the event's roster, Going, for that
  number: the server records nothing once another change set the date.
  A button with no number, `confirm_attendance:<event_id>` (the cards
  and requests posted before the server numbered dates, and the card of
  an event scheduled before it did), is answered as before, for the date
  the event has. Both
  messages are public, so the click is acknowledged with a deferred
  private reply (type 5, flag 64), which is then edited to say how it went
  (see `Bot.Discord.Domain.AttendanceReply`). The click never edits the
  status card: the server records `AttendanceConfirmed`, then
  `RosterChanged`, from which the bot redraws it.

  The reply says the member is Going, whether this click made them so or
  they were already; that the event is no longer available, when there is
  no event the Person may see; that it is not published yet, for a draft;
  that it took place or was cancelled, for an event that took place, is
  settling up, done or cancelled; that its date is not fixed yet, for an
  event gauging interest or picking a date, from a card drawn before the
  event moved on; that the member is not on the roster and should click
  Interested first, for a Person with no participation or one who
  declined; that the date changed since the button was drawn, with the
  date the event has now (read as the Person may see it; when that read
  fails, where the latest request and the status card show it), and to
  click Going or Can't make it again there, for a button drawn for a
  date the event no longer has; that Janus could
  not record their attendance and to ask whoever runs the bot, when the
  server refused it in a way that does not pass with time; and otherwise,
  when the server could not be reached or failed, the Person could not be
  resolved or the bot crashed, which is logged without its arguments, that
  Janus could not confirm their attendance and that clicking Going again
  is safe.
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
    case confirmed(interaction, button_id, person) do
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

      {:error, :date_changed} ->
        schedule = current_schedule(interaction, ButtonId.event_id(button_id), person)
        edit_reply(interaction, AttendanceReply.date_changed(schedule), {:refused, :date_changed})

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
  defp confirmed(interaction, button_id, person) do
    server().confirm_attendance(
      ButtonId.event_id(button_id),
      person.person_id,
      ButtonId.schedule_event_version(button_id)
    )
  catch
    kind, reason ->
      crash = Crash.format_without_arguments(kind, reason, __STACKTRACE__)

      Logger.error(
        "Confirming attendance from the button interaction #{interaction.id} crashed: #{crash}"
      )

      {:error, :crashed}
  end

  # The date the event has now, read as the Person may see it, for the
  # reply to a Going drawn for another date; nil when the read fails, the
  # server client having logged why, or crashes, logged here without its
  # arguments: the reply then sends the member to where the date is shown.
  defp current_schedule(interaction, event_id, person) do
    case server().get_event(event_id, person.person_id) do
      {:ok, event} -> event.schedule
      {:error, _reason} -> nil
    end
  catch
    kind, reason ->
      crash = Crash.format_without_arguments(kind, reason, __STACKTRACE__)

      Logger.error(
        "Reading the event's date after a Going drawn for another date, from the button " <>
          "interaction #{interaction.id}, crashed: #{crash}"
      )

      nil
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
