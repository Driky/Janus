defmodule Bot.Discord.Infrastructure.KeepEventButton do
  @moduledoc """
  The handler of the Keep it button (`keep_event:<event_id>`, see
  `Bot.Discord.Domain.SetupCard.cancel_confirmation/1`), on the private
  confirmation a click on Cancel event answers. The confirmation may be
  stale, so the click is acknowledged with a deferred update (type 6) of
  it, reads the event for the Person who clicked, as Cancel event's click
  does, and turns the confirmation into a line saying nothing changed,
  from the event as it is now, with no button left to click
  (`Bot.Discord.Domain.SetupCard.kept/1`): not cancelled, cancelled
  already by another click or organizer, or past Took place. The server
  is asked to change nothing.

  No event the Person may see says it is no longer available. A read that
  fails (the server could not be reached, failed or refused, the Person
  could not be resolved, or the bot crashed, logged without its
  arguments) still says nothing changed, which stays true, without
  claiming a status (`Bot.Discord.Domain.SetupCard.kept_unchecked/1`).
  An edit Discord refuses, or whose call crashes, is logged.
  """

  @behaviour Bot.Discord.Infrastructure.ButtonHandler

  alias Bot.Discord.Application.ReadEvent
  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.SetupCard
  alias Bot.Discord.Infrastructure.Crash
  alias Bot.Discord.Infrastructure.DiscordCall

  require Logger

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def acknowledgement(_interaction, _button_id), do: {:answer_later, %{type: 6}}

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def handle(interaction, button_id, {:resolved, _member, person}) do
    case read(interaction, ButtonId.event_id(button_id), person) do
      {:ok, event} ->
        edit_reply(interaction, SetupCard.kept(event), :done)

      # A draft the Person no longer organizes, or an event gone.
      {:error, :not_found} ->
        edit_reply(interaction, SetupCard.no_longer_available(), {:refused, :not_found})

      {:error, reason} when reason in [:unavailable, :rejected, :crashed] ->
        say_unchecked(interaction, reason)
    end
  end

  # Without the Person, the event cannot be read for them; the server
  # client and ActingPerson logged why. An unresolved Person is the
  # server's failure, and `:error` a crash of the resolution in the bot.
  def handle(interaction, _button_id, {:unresolved, _member}),
    do: say_unchecked(interaction, :unavailable)

  def handle(interaction, _button_id, :error), do: say_unchecked(interaction, :crashed)

  # Reading the event is the risky step: a crash still gets the member an
  # answer, and is logged without the arguments its stack frames carry.
  defp read(interaction, event_id, person) do
    ReadEvent.run(server(), event_id, person)
  catch
    kind, reason ->
      crash = Crash.format_without_arguments(kind, reason, __STACKTRACE__)

      Logger.error(
        "Reading the event the Keep it of the button interaction #{interaction.id} keeps " <>
          "crashed: #{crash}"
      )

      {:error, :crashed}
  end

  # Nothing changed, which stays true; the line claims no status.
  defp say_unchecked(interaction, reason),
    do: edit_reply(interaction, SetupCard.kept_unchecked(reason), {:refused, reason})

  # The confirmation becomes one line, with no button left to click.
  defp edit_reply(interaction, content, answer) do
    edit = %{content: content, components: []}

    case DiscordCall.guarded(fn -> discord_api().edit_interaction_response(interaction, edit) end) do
      {:ok, _message} ->
        answer

      {:error, why} ->
        Logger.error(
          "Could not edit the confirmation of the button interaction #{interaction.id} " <>
            "after keeping the event: #{inspect(why)}"
        )

        {:answer_failed, answer}

      {:crashed, crash} ->
        Logger.error(
          "The call to Discord that edits the confirmation of the button interaction " <>
            "#{interaction.id} after keeping the event crashed, so whether Discord got it is " <>
            "unknown: " <> crash
        )

        {:answer_unknown, answer}
    end
  end

  defp server, do: Application.fetch_env!(:bot, :server)

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end
