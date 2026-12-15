defmodule Bot.Discord.Infrastructure.RefreshEventViewButton do
  @moduledoc """
  The handler of the Refresh button on the Overview tab of the personal
  event view (`refresh_event_view:<event_id>`, see
  `Bot.Discord.Domain.OverviewTab`), and of the Overview button on its
  Dates tab (`show_overview_tab:<event_id>`, see
  `Bot.Discord.Domain.DatesTab`), which draws the Overview tab in the
  Dates tab's place. A private card is a snapshot, so a click reads the
  view again, for the Person who clicked
  (`Bot.Discord.Application.ReadPersonalEventView`), and draws the
  Overview tab in place, its Refresh included: the click is acknowledged
  with a deferred update (type 6) of the message the button sits on. It
  only reads: unlike the setup card's Refresh, it draws no forum post.

  No event the Person may see turns the tab into a line saying it is no
  longer available, with nothing left to click. When the server could
  not be reached, failed or refused, the Person could not be resolved
  (`:unavailable`, `:rejected`), or the bot crashed reading the view or
  drawing the tab (`:crashed`, logged without its arguments), the tab
  stays as it was, still true as of its last draw, and a private
  follow-up says it was not refreshed, or the Overview tab not shown, and
  what may fix it (`Bot.Discord.Domain.OverviewTab.refresh_failure/1`,
  `Bot.Discord.Domain.OverviewTab.not_drawn_in_place/1`). An edit or
  follow-up Discord refuses, or whose call crashes, is logged.
  """

  @behaviour Bot.Discord.Infrastructure.ButtonHandler

  alias Bot.Discord.Application.ReadPersonalEventView
  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.OverviewTab
  alias Bot.Discord.Infrastructure.Crash
  alias Bot.Discord.Infrastructure.DiscordCall
  alias Bot.Discord.Infrastructure.OverviewTabMessage

  require Logger

  @refresh OverviewTab.refresh_action()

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
        say_not_refreshed(interaction, button_id, reason)
    end
  end

  # Without the Person, the view cannot be read for them; the server
  # client and ActingPerson logged why. An unresolved Person is the
  # server's failure, and `:error` a crash of the resolution in the bot.
  def handle(interaction, button_id, {:unresolved, _member}),
    do: say_not_refreshed(interaction, button_id, :unavailable)

  def handle(interaction, button_id, :error),
    do: say_not_refreshed(interaction, button_id, :crashed)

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
  defp say_not_refreshed(interaction, button_id, reason) do
    message = %{content: failure(ButtonId.action(button_id), reason), flags: 64}

    # Nostrum answers {:ok} when it does not wait for the created message.
    case DiscordCall.guarded(fn ->
           discord_api().create_followup_message(interaction, message)
         end) do
      {:ok} ->
        {:refused, reason}

      {:ok, _message} ->
        {:refused, reason}

      {:error, why} ->
        Logger.error(
          "Could not say that the overview tab of the button interaction #{interaction.id} " <>
            "was not refreshed: #{inspect(why)}"
        )

        {:answer_failed, {:refused, reason}}

      {:crashed, crash} ->
        Logger.error(
          "The call to Discord that says the overview tab of the button interaction " <>
            "#{interaction.id} was not refreshed crashed, so whether Discord got it is unknown: " <>
            crash
        )

        {:answer_unknown, {:refused, reason}}
    end
  end

  defp failure(@refresh, reason), do: OverviewTab.refresh_failure(reason)
  defp failure(_overview, reason), do: OverviewTab.not_drawn_in_place(reason)

  # The click is a new interaction, so Discord lets the bot edit the tab
  # for 15 minutes from now, however old the tab is.
  defp edit_tab(interaction, edit, answer) do
    case DiscordCall.guarded(fn -> discord_api().edit_interaction_response(interaction, edit) end) do
      {:ok, _message} ->
        answer

      {:error, why} ->
        Logger.error(
          "Could not refresh the overview tab of the button interaction #{interaction.id}: " <>
            inspect(why)
        )

        {:answer_failed, answer}

      {:crashed, crash} ->
        Logger.error(
          "The call to Discord that refreshes the overview tab of the button interaction " <>
            "#{interaction.id} crashed, so whether Discord got it is unknown: #{crash}"
        )

        {:answer_unknown, answer}
    end
  end

  defp server, do: Application.fetch_env!(:bot, :server)

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end
