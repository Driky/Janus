defmodule Bot.Discord.Infrastructure.DeclineParticipationButton do
  @moduledoc """
  The handler of the Can't make it button on an event's status card
  (`decline_participation:<event_id>`, see `Bot.Discord.Domain.StatusCard`).
  A click asks the server to decline the participation of the Person who
  clicked, which makes them Declined. The click is acknowledged with a
  deferred private reply (type 5, flag 64), which is then edited to say
  how it went (see `Bot.Discord.Domain.DeclineReply`).
  """

  @behaviour Bot.Discord.Infrastructure.ButtonHandler

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.DeclineReply
  alias Bot.Discord.Infrastructure.CommandHandler

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def acknowledgement(_interaction, _button_id),
    do: {:answer_later, CommandHandler.deferred_private_response()}

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def handle(interaction, button_id, {:resolved, _member, person}) do
    case server().decline_participation(ButtonId.event_id(button_id), person.person_id) do
      :ok ->
        edit_reply(interaction, DeclineReply.declined(), :done)

      {:error, :not_found} ->
        edit_reply(interaction, DeclineReply.no_longer_available(), {:refused, :not_found})

      {:error, :not_published} ->
        edit_reply(interaction, DeclineReply.not_published(), {:refused, :not_published})

      {:error, :no_longer_open} ->
        edit_reply(interaction, DeclineReply.no_longer_open(), {:refused, :no_longer_open})
    end
  end

  defp edit_reply(interaction, content, answer) do
    {:ok, _message} = discord_api().edit_interaction_response(interaction, %{content: content})
    answer
  end

  defp server, do: Application.fetch_env!(:bot, :server)

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end
