defmodule Bot.Discord.Infrastructure.OpenDatesTabButton do
  @moduledoc """
  The handler of the Vote button on an event's status card
  (`open_dates_tab:<event_id>`, see `Bot.Discord.Domain.StatusCard`),
  drawn while the event's date poll is open, and on each bump of the poll
  (`Bot.Discord.Domain.PollBump`). A click reads the event and
  its current date poll for the Person who clicked and shows them their
  Dates tab (`Bot.Discord.Domain.DatesTab`), drawn as Details then Dates
  draws it (`Bot.Discord.Infrastructure.DatesTabDrawing`), so they vote
  from its dropdown. Both are public, so the click is
  acknowledged with a deferred private reply (type 5, flag 64), which is
  then edited to show the tab; the Overview tab's Dates, whose message is
  private already, is an action of its own, which draws the tab in place
  (`Bot.Discord.Infrastructure.DatesTabButton`).

  A click on a button drawn before the poll closed, or before the event
  stopped picking a date, opens the tab all the same: it says where the
  poll stands, and has no dropdown.

  The reply says instead that the event is no longer available when there
  is no event the Person may see, and that the Dates tab could not be
  shown (`Bot.Discord.Domain.DatesTab.not_drawn/2`) when the server could
  not be reached or failed or the Person could not be resolved
  (`:unavailable`), the server refused (`:rejected`), or the bot crashed
  reading the poll or drawing the tab (`:crashed`, logged without its
  arguments). Clicking again is safe: the click only reads. A reply
  Discord refuses, or whose call crashes, is logged.
  """

  @behaviour Bot.Discord.Infrastructure.ButtonHandler

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.DatesTab
  alias Bot.Discord.Infrastructure.CommandHandler
  alias Bot.Discord.Infrastructure.DatesTabDrawing
  alias Bot.Discord.Infrastructure.DiscordCall

  require Logger

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def acknowledgement(_interaction, _button_id),
    do: {:answer_later, CommandHandler.deferred_private_response()}

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def handle(interaction, button_id, {:resolved, _member, person}) do
    case DatesTabDrawing.edit(interaction, ButtonId.event_id(button_id), person) do
      {:ok, edit} ->
        edit_reply(interaction, edit, :done)

      {:error, :not_found} ->
        edit_reply(
          interaction,
          %{content: DatesTab.no_longer_available()},
          {:refused, :not_found}
        )

      {:error, reason} when reason in [:unavailable, :rejected, :crashed] ->
        say_not_shown(interaction, reason)
    end
  end

  # Without the Person, the poll cannot be read for them; the server
  # client and ActingPerson logged why. An unresolved Person is the
  # server's failure, and `:error` a crash of the resolution in the bot.
  def handle(interaction, _button_id, {:unresolved, _member}),
    do: say_not_shown(interaction, :unavailable)

  def handle(interaction, _button_id, :error), do: say_not_shown(interaction, :crashed)

  defp say_not_shown(interaction, reason),
    do: edit_reply(interaction, %{content: DatesTab.not_drawn(:open, reason)}, {:refused, reason})

  defp edit_reply(interaction, edit, answer) do
    case DiscordCall.guarded(fn -> discord_api().edit_interaction_response(interaction, edit) end) do
      {:ok, _message} ->
        answer

      {:error, why} ->
        Logger.error(
          "Could not edit the private reply of the button interaction #{interaction.id} " <>
            "with the dates tab: #{inspect(why)}"
        )

        {:answer_failed, answer}

      {:crashed, crash} ->
        Logger.error(
          "The call to Discord that edits the private reply of the button interaction " <>
            "#{interaction.id} with the dates tab crashed, so whether Discord got it is " <>
            "unknown: #{crash}"
        )

        {:answer_unknown, answer}
    end
  end

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end
