defmodule Bot.Discord.Infrastructure.DeclineParticipationButton do
  @moduledoc """
  The handler of the Can't make it button on an event's status card and on
  its confirm request (`decline_participation:<event_id>`, see
  `Bot.Discord.Domain.StatusCard` and
  `Bot.Discord.Domain.ConfirmRequest`), which the card offers wherever it
  offers Interested, and the request offers as the card does. A click asks
  the server to decline the participation of the Person who clicked, which
  makes them Declined, off the event's roster, whether or not they had a
  participation. Both messages are public, so the click is acknowledged
  with a deferred private reply (type 5, flag 64), which is then edited to
  say how it went (see `Bot.Discord.Domain.DeclineReply`). The click never
  edits the status card: the server records `ParticipationDeclined`, then
  `RosterChanged` when the Person was on the roster, from which the bot
  redraws it.

  The reply says the member is marked as not coming and can click
  Interested to come back, whether this click declined or they had
  declined already; that the event is no longer available, when there is
  no event the Person may see; that it is not published yet, for a draft;
  that it took place or was cancelled, for an event that took place, is
  settling up, done or cancelled, from a card drawn before the event moved
  on; that they withdrew from the event and Interested brings them back,
  for a member who withdrew, whom the server keeps Withdrawn; that Janus
  could not record it and to ask whoever runs the bot, when
  the server refused it in a way that does not pass with time; and
  otherwise, when the server could not be reached or failed, the Person
  could not be resolved or the bot crashed, which is logged without its
  arguments, that Janus could not mark them as not coming and that
  clicking Can't make it again is safe.
  """

  @behaviour Bot.Discord.Infrastructure.ButtonHandler

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.DeclineReply
  alias Bot.Discord.Infrastructure.CommandHandler
  alias Bot.Discord.Infrastructure.Crash
  alias Bot.Discord.Infrastructure.DiscordCall

  require Logger

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def acknowledgement(_interaction, _button_id),
    do: {:answer_later, CommandHandler.deferred_private_response()}

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def handle(interaction, button_id, {:resolved, _member, person}) do
    case declined(interaction, button_id, person) do
      :ok ->
        edit_reply(interaction, DeclineReply.declined(), :done)

      {:error, :not_found} ->
        edit_reply(interaction, DeclineReply.no_longer_available(), {:refused, :not_found})

      {:error, :not_published} ->
        edit_reply(interaction, DeclineReply.not_published(), {:refused, :not_published})

      {:error, :no_longer_open} ->
        edit_reply(interaction, DeclineReply.no_longer_open(), {:refused, :no_longer_open})

      {:error, :withdrawn} ->
        edit_reply(interaction, DeclineReply.withdrawn(), {:refused, :withdrawn})

      {:error, :date_changed} ->
        {:ok, event} = server().get_event(ButtonId.event_id(button_id), person.person_id)

        edit_reply(
          interaction,
          DeclineReply.date_changed(event.schedule),
          {:refused, :date_changed}
        )

      {:error, :rejected} ->
        edit_reply(interaction, DeclineReply.not_recorded(), {:refused, :rejected})

      {:error, reason} when reason in [:unavailable, :crashed] ->
        edit_reply(interaction, DeclineReply.not_confirmed(), {:refused, reason})
    end
  end

  # Without the Person, no decline can be recorded for them; the server
  # client and ActingPerson logged why. An unresolved Person is the
  # server's failure, and `:error` a crash of the resolution in the bot.
  def handle(interaction, _button_id, {:unresolved, _member}),
    do: edit_reply(interaction, DeclineReply.not_confirmed(), {:refused, :unavailable})

  def handle(interaction, _button_id, :error),
    do: edit_reply(interaction, DeclineReply.not_confirmed(), {:refused, :crashed})

  # A crash of the decline still gets the member an answer, and is logged
  # without the arguments its stack frames carry.
  defp declined(interaction, button_id, person) do
    server().decline_participation(
      ButtonId.event_id(button_id),
      person.person_id,
      ButtonId.schedule_event_version(button_id)
    )
  catch
    kind, reason ->
      crash = Crash.format_without_arguments(kind, reason, __STACKTRACE__)

      Logger.error(
        "Declining participation from the button interaction #{interaction.id} crashed: #{crash}"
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
            "after declining participation: #{inspect(why)}"
        )

        {:answer_failed, answer}

      {:crashed, crash} ->
        Logger.error(
          "The call to Discord that edits the private reply of the button interaction " <>
            "#{interaction.id} after declining participation crashed, so whether Discord got " <>
            "it is unknown: " <> crash
        )

        {:answer_unknown, answer}
    end
  end

  defp server, do: Application.fetch_env!(:bot, :server)

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end
