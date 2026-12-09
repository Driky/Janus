defmodule Bot.Discord.Infrastructure.DeclareInterestButton do
  @moduledoc """
  The handler of the Interested button on an event's status card
  (`declare_interest:<event_id>`, see `Bot.Discord.Domain.StatusCard`). A
  click asks the server to declare the interest of the Person who
  clicked, which puts them on the event's roster, Interested. The status
  card is public, so the click is acknowledged with a deferred private
  reply (type 5, flag 64), which is then edited to say how it went (see
  `Bot.Discord.Domain.InterestReply`). The click never edits the status
  card: the server records `InterestDeclared`, from which the bot redraws
  it.
  """

  @behaviour Bot.Discord.Infrastructure.ButtonHandler

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.InterestReply
  alias Bot.Discord.Infrastructure.CommandHandler
  alias Bot.Discord.Infrastructure.DiscordCall

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def acknowledgement(_interaction, _button_id),
    do: {:answer_later, CommandHandler.deferred_private_response()}

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def handle(interaction, button_id, {:resolved, _member, person}) do
    case server().declare_interest(ButtonId.event_id(button_id), person.person_id) do
      :ok ->
        edit_reply(interaction, InterestReply.interested(), :done)

      {:error, :not_found} ->
        edit_reply(interaction, InterestReply.no_longer_available(), {:refused, :not_found})

      {:error, reason} when reason in [:not_published, :no_longer_open] ->
        edit_reply(interaction, InterestReply.no_longer_takes_interest(), {:refused, reason})
    end
  end

  defp edit_reply(interaction, content, answer) do
    {:ok, _message} =
      DiscordCall.guarded(fn ->
        discord_api().edit_interaction_response(interaction, %{content: content})
      end)

    answer
  end

  defp server, do: Application.fetch_env!(:bot, :server)

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end
