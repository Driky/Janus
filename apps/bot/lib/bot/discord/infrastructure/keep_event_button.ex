defmodule Bot.Discord.Infrastructure.KeepEventButton do
  @moduledoc """
  The handler of the Keep it button (`keep_event:<event_id>`, see
  `Bot.Discord.Domain.SetupCard.cancel_confirmation/1`), on the private
  confirmation a click on Cancel event answers. The confirmation may be
  stale, so the click is acknowledged with a deferred update (type 6) of
  it, reads the event for the Person who clicked, as Cancel event's click
  does, and turns the confirmation into a line saying nothing changed,
  from the event as it is now, with no button left to click.
  """

  @behaviour Bot.Discord.Infrastructure.ButtonHandler

  alias Bot.Discord.Application.ReadEvent
  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.SetupCard

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def acknowledgement(_interaction, _button_id), do: {:answer_later, %{type: 6}}

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def handle(interaction, button_id, {:resolved, _member, person}) do
    {:ok, event} = ReadEvent.run(server(), ButtonId.event_id(button_id), person)

    {:ok, _message} =
      discord_api().edit_interaction_response(interaction, %{
        content: SetupCard.kept(event),
        components: []
      })

    :done
  end

  defp server, do: Application.fetch_env!(:bot, :server)

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end
