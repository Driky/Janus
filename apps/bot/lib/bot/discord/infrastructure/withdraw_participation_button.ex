defmodule Bot.Discord.Infrastructure.WithdrawParticipationButton do
  @moduledoc """
  The handler of the Withdraw button on the Overview tab of the personal
  event view (`withdraw:<event_id>`, see `Bot.Discord.Domain.OverviewTab`),
  which the tab offers to a viewer Interested or Going while the event is
  gauging interest, picking a date or scheduled. A click asks the server
  to withdraw the Person who clicked, which makes them Withdrawn, off the
  event's roster, with no confirmation step: the click withdraws. It then
  reads their view again (`Bot.Discord.Application.ReadPersonalEventView`)
  and redraws the tab in place, as Refresh does, now showing them
  Withdrawn, with no Withdraw: the click is acknowledged with a deferred
  update (type 6) of the message the button sits on. The click tells
  nobody else: the server records `ParticipantWithdrew`, from which the
  bot tells the organizers in the event's post, then `RosterChanged`,
  from which it redraws the status card.
  """

  @behaviour Bot.Discord.Infrastructure.ButtonHandler

  alias Bot.Discord.Application.ReadPersonalEventView
  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.OverviewTab
  alias Bot.Discord.Infrastructure.DiscordCall
  alias Bot.Discord.Infrastructure.OverviewTabMessage

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def acknowledgement(_interaction, _button_id), do: {:answer_later, %{type: 6}}

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def handle(interaction, button_id, {:resolved, _member, person}) do
    event_id = ButtonId.event_id(button_id)
    :ok = server().withdraw_participation(event_id, person.person_id)
    {:ok, view} = ReadPersonalEventView.run(server(), event_id, person)
    edit_tab(interaction, view |> OverviewTab.card() |> OverviewTabMessage.edit(), :done)
  end

  # The click is a new interaction, so Discord lets the bot edit the tab
  # for 15 minutes from now, however old the tab is.
  defp edit_tab(interaction, edit, answer) do
    case DiscordCall.guarded(fn -> discord_api().edit_interaction_response(interaction, edit) end) do
      {:ok, _message} -> answer
    end
  end

  defp server, do: Application.fetch_env!(:bot, :server)

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end
