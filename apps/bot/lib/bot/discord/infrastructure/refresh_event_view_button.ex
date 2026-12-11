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
  alias Bot.Discord.Infrastructure.OverviewTabMessage

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def acknowledgement(_interaction, _button_id), do: {:answer_later, %{type: 6}}

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def handle(interaction, button_id, {:resolved, _member, person}) do
    case ReadPersonalEventView.run(server(), ButtonId.event_id(button_id), person) do
      {:ok, view} ->
        edit_tab(interaction, view |> OverviewTab.card() |> OverviewTabMessage.edit(), :done)

      # No event the Person may see: the tab says so, with nothing left
      # to click.
      {:error, :not_found} ->
        edit_tab(
          interaction,
          %{content: OverviewTab.no_longer_available(), embeds: [], components: []},
          {:refused, :not_found}
        )
    end
  end

  defp edit_tab(interaction, edit, answer) do
    {:ok, _message} = discord_api().edit_interaction_response(interaction, edit)
    answer
  end

  defp server, do: Application.fetch_env!(:bot, :server)

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end
