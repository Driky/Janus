defmodule Bot.Discord.Infrastructure.RefreshEventViewButton do
  @moduledoc """
  The handler of the Refresh button on the Overview tab of the personal
  event view (`refresh_event_view:<event_id>`, see
  `Bot.Discord.Domain.OverviewTab`). A private card is a snapshot, so a
  click reads the view again, for the Person who clicked
  (`Bot.Discord.Application.ReadPersonalEventView`), and redraws the tab
  in place, its Refresh included: the click is acknowledged with a
  deferred update (type 6) of the message the button sits on. It only
  reads: unlike the setup card's Refresh, it draws no forum post.
  """

  @behaviour Bot.Discord.Infrastructure.ButtonHandler

  alias Bot.Discord.Application.ReadPersonalEventView
  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.OverviewTab
  alias Bot.Discord.Infrastructure.Crash
  alias Bot.Discord.Infrastructure.OverviewTabMessage

  require Logger

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def acknowledgement(_interaction, _button_id), do: {:answer_later, %{type: 6}}

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def handle(interaction, button_id, {:resolved, _member, person}) do
    case redrawn(interaction, ButtonId.event_id(button_id), person) do
      {:ok, edit} ->
        edit_tab(interaction, edit, :done)

      # No event the Person may see: the tab says so, with nothing left
      # to click.
      {:error, :not_found} ->
        edit_tab(
          interaction,
          %{content: OverviewTab.no_longer_available(), embeds: [], components: []},
          {:refused, :not_found}
        )

      {:error, reason} when reason in [:unavailable, :rejected, :crashed] ->
        say_not_refreshed(interaction, reason)
    end
  end

  # Without the Person, the view cannot be read for them; the server
  # client and ActingPerson logged why. An unresolved Person is the
  # server's failure, and `:error` a crash of the resolution in the bot.
  def handle(interaction, _button_id, {:unresolved, _member}),
    do: say_not_refreshed(interaction, :unavailable)

  def handle(interaction, _button_id, :error), do: say_not_refreshed(interaction, :crashed)

  # Reading the view and drawing its tab are the risky steps: a crash of
  # either leaves the tab as it was, with a private notice.
  defp redrawn(interaction, event_id, person) do
    with {:ok, view} <- ReadPersonalEventView.run(server(), event_id, person),
         do: {:ok, view |> OverviewTab.card() |> OverviewTabMessage.edit()}
  catch
    kind, reason ->
      crash = Crash.format_without_arguments(kind, reason, __STACKTRACE__)

      Logger.error(
        "Refreshing the overview tab of the button interaction #{interaction.id} crashed: #{crash}"
      )

      {:error, :crashed}
  end

  # The tab stays as it was, still true as of its last draw: a private
  # message beside it says the refresh failed. Editing the tab instead
  # would drop the view it shows for an error.
  defp say_not_refreshed(interaction, reason) do
    message = %{content: OverviewTab.refresh_failure(reason), flags: 64}
    discord_api().create_followup_message(interaction, message)
    {:refused, reason}
  end

  defp edit_tab(interaction, edit, answer) do
    {:ok, _message} = discord_api().edit_interaction_response(interaction, edit)
    answer
  end

  defp server, do: Application.fetch_env!(:bot, :server)

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end
