defmodule Bot.Discord.Infrastructure.OpenEventViewButton do
  @moduledoc """
  The handler of the Details button on an event's status card
  (`open_event_view:<event_id>`, see `Bot.Discord.Domain.StatusCard`). A
  click reads the personal event view of the Person who clicked from the
  server and shows it on its Overview tab (see
  `Bot.Discord.Domain.OverviewTab`). The status card is public, so the
  click is acknowledged with a deferred private reply (type 5, flag 64),
  which is then edited to show the view.
  """

  @behaviour Bot.Discord.Infrastructure.ButtonHandler

  alias Bot.Discord.Application.ReadPersonalEventView
  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.OverviewTab
  alias Bot.Discord.Infrastructure.CommandHandler
  alias Bot.Discord.Infrastructure.OverviewTabMessage

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def acknowledgement(_interaction, _button_id),
    do: {:answer_later, CommandHandler.deferred_private_response()}

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def handle(interaction, button_id, {:resolved, _member, person}) do
    case ReadPersonalEventView.run(server(), ButtonId.event_id(button_id), person) do
      {:ok, view} ->
        edit_reply(interaction, view |> OverviewTab.card() |> OverviewTabMessage.edit(), :done)

      {:error, :not_found} ->
        edit_reply(
          interaction,
          %{content: OverviewTab.no_longer_available()},
          {:refused, :not_found}
        )

      {:error, reason} when reason in [:unavailable, :rejected] ->
        say_not_shown(interaction, reason)
    end
  end

  # Without the Person, there is no view to read for them; the server
  # client and ActingPerson logged why. An unresolved Person is the
  # server's failure, and `:error` a crash of the resolution in the bot.
  def handle(interaction, _button_id, {:unresolved, _member}),
    do: say_not_shown(interaction, :unavailable)

  def handle(interaction, _button_id, :error), do: say_not_shown(interaction, :crashed)

  defp say_not_shown(interaction, reason),
    do: edit_reply(interaction, %{content: OverviewTab.not_shown(reason)}, {:refused, reason})

  defp edit_reply(interaction, edit, answer) do
    {:ok, _message} = discord_api().edit_interaction_response(interaction, edit)
    answer
  end

  defp server, do: Application.fetch_env!(:bot, :server)

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end
