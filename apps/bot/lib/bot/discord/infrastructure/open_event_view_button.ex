defmodule Bot.Discord.Infrastructure.OpenEventViewButton do
  @moduledoc """
  The handler of the Details button on an event's status card
  (`open_event_view:<event_id>`, see `Bot.Discord.Domain.StatusCard`). A
  click reads the personal event view of the Person who clicked from the
  server and shows it on its Overview tab (see
  `Bot.Discord.Domain.OverviewTab`). The status card is public, so the
  click is acknowledged with a deferred private reply (type 5, flag 64),
  which is then edited to show the view, through the same edit the tab's
  Refresh redraws it with (`Bot.Discord.Infrastructure.RefreshEventViewButton`),
  so the tab carries its Refresh from the start.

  The reply says instead that the event is no longer available when
  there is no event the Person may see, and that the event could not be
  shown (`Bot.Discord.Domain.OverviewTab.not_shown/1`) when the server
  could not be reached or failed or the Person could not be resolved
  (`:unavailable`), the server refused (`:rejected`), or the bot crashed
  reading the view or drawing the tab (`:crashed`, logged without its
  arguments). Clicking again is safe: the view only reads. A reply
  Discord refuses, or whose call crashes, is logged.
  """

  @behaviour Bot.Discord.Infrastructure.ButtonHandler

  alias Bot.Discord.Application.ReadPersonalEventView
  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.OverviewTab
  alias Bot.Discord.Infrastructure.CommandHandler
  alias Bot.Discord.Infrastructure.Crash
  alias Bot.Discord.Infrastructure.DiscordCall
  alias Bot.Discord.Infrastructure.OverviewTabMessage

  require Logger

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def acknowledgement(_interaction, _button_id),
    do: {:answer_later, CommandHandler.deferred_private_response()}

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def handle(interaction, button_id, {:resolved, _member, person}) do
    case shown(interaction, ButtonId.event_id(button_id), person) do
      {:ok, edit} ->
        edit_reply(interaction, edit, :done)

      {:error, :not_found} ->
        edit_reply(
          interaction,
          %{content: OverviewTab.no_longer_available()},
          {:refused, :not_found}
        )

      {:error, reason} when reason in [:unavailable, :rejected, :crashed] ->
        say_not_shown(interaction, reason)
    end
  end

  # Without the Person, there is no view to read for them; the server
  # client and ActingPerson logged why. An unresolved Person is the
  # server's failure, and `:error` a crash of the resolution in the bot.
  def handle(interaction, _button_id, {:unresolved, _member}),
    do: say_not_shown(interaction, :unavailable)

  def handle(interaction, _button_id, :error), do: say_not_shown(interaction, :crashed)

  # Reading the view and drawing its tab are the risky steps: a crash of
  # either still gets the member an answer, and is logged without the
  # arguments its stack frames carry.
  defp shown(interaction, event_id, person) do
    with {:ok, view} <- ReadPersonalEventView.run(server(), event_id, person),
         do: {:ok, view |> OverviewTab.card() |> OverviewTabMessage.edit()}
  catch
    kind, reason ->
      crash = Crash.format_without_arguments(kind, reason, __STACKTRACE__)

      Logger.error(
        "Showing the personal event view of the button interaction #{interaction.id} " <>
          "crashed: #{crash}"
      )

      {:error, :crashed}
  end

  defp say_not_shown(interaction, reason),
    do: edit_reply(interaction, %{content: OverviewTab.not_shown(reason)}, {:refused, reason})

  defp edit_reply(interaction, edit, answer) do
    case DiscordCall.guarded(fn -> discord_api().edit_interaction_response(interaction, edit) end) do
      {:ok, _message} ->
        answer

      {:error, why} ->
        Logger.error(
          "Could not edit the private reply of the button interaction #{interaction.id} " <>
            "with the personal event view: #{inspect(why)}"
        )

        {:answer_failed, answer}

      {:crashed, crash} ->
        Logger.error(
          "The call to Discord that edits the private reply of the button interaction " <>
            "#{interaction.id} with the personal event view crashed, so whether Discord got " <>
            "it is unknown: " <> crash
        )

        {:answer_unknown, answer}
    end
  end

  defp server, do: Application.fetch_env!(:bot, :server)

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end
