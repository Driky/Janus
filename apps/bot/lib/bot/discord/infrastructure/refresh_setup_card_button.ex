defmodule Bot.Discord.Infrastructure.RefreshSetupCardButton do
  @moduledoc """
  The handler of the Refresh button on a setup card
  (`refresh_setup_card:<event_id>`, see `Bot.Discord.Domain.SetupCard`). A
  private card is a snapshot, so a click reads the event again, for the
  Person who clicked (`Bot.Discord.Application.ReadEvent`), and redraws the
  card in place: the click is acknowledged with a deferred update (type 6)
  of the message the button sits on.
  """

  @behaviour Bot.Discord.Infrastructure.ButtonHandler

  alias Bot.Discord.Application.ReadEvent
  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.SetupCard
  alias Bot.Discord.Infrastructure.SetupCardMessage

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def acknowledgement(_interaction, _button_id), do: %{type: 6}

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def handle(interaction, button_id, {:resolved, _member, person}) do
    case ReadEvent.run(server(), ButtonId.event_id(button_id), person) do
      {:ok, event} ->
        edit_card(interaction, event |> SetupCard.card() |> SetupCardMessage.edit())

      # No event the Person may see: the card says so, with nothing left
      # to click.
      {:error, :not_found} ->
        edit_card(interaction, %{
          content: SetupCard.no_longer_available(),
          embeds: [],
          components: []
        })
    end
  end

  defp edit_card(interaction, edit) do
    {:ok, _message} = discord_api().edit_interaction_response(interaction, edit)
    :ok
  end

  defp server, do: Application.fetch_env!(:bot, :server)

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end
