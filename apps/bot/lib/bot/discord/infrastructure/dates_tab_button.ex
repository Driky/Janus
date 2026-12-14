defmodule Bot.Discord.Infrastructure.DatesTabButton do
  @moduledoc """
  The handler of the buttons that draw the Dates tab of the personal
  event view (`Bot.Discord.Domain.DatesTab`) in place: the Overview tab's
  Dates (`show_dates_tab:<event_id>`), which draws it in the Overview
  tab's place, and the Dates tab's own Refresh
  (`refresh_dates_tab:<event_id>`), which redraws it. A click reads the
  event and its current date poll again, for the Person who clicked
  (`Bot.Discord.Application.ReadDatesTab`), and edits the message the
  button sits on: the click is acknowledged with a deferred update (type
  6) of it. It only reads.

  No event the Person may see turns the tab into a line saying it is no
  longer available, with nothing left to click. When the server could
  not be reached, failed or refused, the Person could not be resolved
  (`:unavailable`, `:rejected`), or the bot crashed reading the poll or
  drawing the tab (`:crashed`, logged without its arguments), the tab
  clicked on stays as it was, and a private follow-up says the Dates tab
  could not be shown, or this tab refreshed, and what may fix it
  (`Bot.Discord.Domain.DatesTab.not_drawn/2`). An edit or follow-up
  Discord refuses, or whose call crashes, is logged.
  """

  @behaviour Bot.Discord.Infrastructure.ButtonHandler

  alias Bot.Discord.Application.ReadDatesTab
  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.DatesTab
  alias Bot.Discord.Infrastructure.Crash
  alias Bot.Discord.Infrastructure.DatesTabMessage
  alias Bot.Discord.Infrastructure.DiscordCall

  require Logger

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def acknowledgement(_interaction, _button_id), do: {:answer_later, %{type: 6}}

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def handle(interaction, button_id, {:resolved, _member, person}) do
    case drawn(interaction, ButtonId.event_id(button_id), person) do
      {:ok, edit} ->
        edit_tab(interaction, edit, :done)

      # No event the Person may see: the tab says so, with nothing left
      # to click.
      {:error, :not_found} ->
        edit_tab(
          interaction,
          %{content: DatesTab.no_longer_available(), embeds: [], components: []},
          {:refused, :not_found}
        )

      {:error, reason} when reason in [:unavailable, :rejected, :crashed] ->
        say_not_drawn(interaction, button_id, reason)
    end
  end

  # Without the Person, the poll cannot be read for them; the server
  # client and ActingPerson logged why. An unresolved Person is the
  # server's failure, and `:error` a crash of the resolution in the bot.
  def handle(interaction, button_id, {:unresolved, _member}),
    do: say_not_drawn(interaction, button_id, :unavailable)

  def handle(interaction, button_id, :error), do: say_not_drawn(interaction, button_id, :crashed)

  @doc """
  The edit that draws the Dates tab of the event `event_id` for `person`,
  read again, or why it cannot be drawn. A crash reading the poll or
  drawing the tab is logged without its arguments, naming `interaction`.
  A vote (`Bot.Discord.Infrastructure.VoteOnDatesSelect`) redraws the
  tab through it too.
  """
  @spec drawn(Nostrum.Struct.Interaction.t(), String.t(), map()) ::
          {:ok, map()} | {:error, :not_found | :unavailable | :rejected | :crashed}
  def drawn(interaction, event_id, person) do
    with {:ok, {event, poll}} <- ReadDatesTab.run(server(), event_id, person),
         do: {:ok, event |> DatesTab.card(poll) |> DatesTabMessage.edit()}
  catch
    kind, reason ->
      crash = Crash.format_without_arguments(kind, reason, __STACKTRACE__)

      Logger.error("Drawing the dates tab of the interaction #{interaction.id} crashed: #{crash}")

      {:error, :crashed}
  end

  # The tab clicked on stays as it was: a private message beside it says
  # why. Editing it instead would drop what it shows for an error.
  defp say_not_drawn(interaction, button_id, reason) do
    message = %{content: DatesTab.not_drawn(drawing(button_id), reason), flags: 64}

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
          "Could not say that the dates tab of the button interaction #{interaction.id} " <>
            "was not drawn: #{inspect(why)}"
        )

        {:answer_failed, {:refused, reason}}

      {:crashed, crash} ->
        Logger.error(
          "The call to Discord that says the dates tab of the button interaction " <>
            "#{interaction.id} was not drawn crashed, so whether Discord got it is unknown: " <>
            crash
        )

        {:answer_unknown, {:refused, reason}}
    end
  end

  defp drawing(button_id) do
    if ButtonId.action(button_id) == DatesTab.refresh_action(), do: :refresh, else: :open
  end

  # The click is a new interaction, so Discord lets the bot edit the tab
  # for 15 minutes from now, however old the tab is.
  defp edit_tab(interaction, edit, answer) do
    case DiscordCall.guarded(fn -> discord_api().edit_interaction_response(interaction, edit) end) do
      {:ok, _message} ->
        answer

      {:error, why} ->
        Logger.error(
          "Could not draw the dates tab of the button interaction #{interaction.id}: " <>
            inspect(why)
        )

        {:answer_failed, answer}

      {:crashed, crash} ->
        Logger.error(
          "The call to Discord that draws the dates tab of the button interaction " <>
            "#{interaction.id} crashed, so whether Discord got it is unknown: #{crash}"
        )

        {:answer_unknown, answer}
    end
  end

  defp server, do: Application.fetch_env!(:bot, :server)

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end
