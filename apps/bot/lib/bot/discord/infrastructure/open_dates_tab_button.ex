defmodule Bot.Discord.Infrastructure.OpenDatesTabButton do
  @moduledoc """
  The handler of the Vote button on an event's status card
  (`open_dates_tab:<event_id>`, see `Bot.Discord.Domain.StatusCard`).
  """

  @behaviour Bot.Discord.Infrastructure.ButtonHandler

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.DatesTab
  alias Bot.Discord.Infrastructure.CommandHandler
  alias Bot.Discord.Infrastructure.DatesTabDrawing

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
    {:ok, _message} = discord_api().edit_interaction_response(interaction, edit)
    answer
  end

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end
