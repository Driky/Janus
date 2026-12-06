defmodule Bot.Discord.Infrastructure.PublishEventButton do
  @moduledoc """
  The handler of the Publish button on a draft's setup card
  (`publish_event:<event_id>`, see `Bot.Discord.Domain.SetupCard`). A
  click asks the server to publish the event for the Person who clicked,
  in the Discord server the member acts in, so a server admin there may
  publish it as organizer, then redraws the card in place from the event
  the server returned: the click is acknowledged with a deferred update
  (type 6) of the message the button sits on. The server records
  `EventPublished`, from which the bot creates the forum post.
  """

  @behaviour Bot.Discord.Infrastructure.ButtonHandler

  alias Bot.Discord.Application.ReadEvent
  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.SetupCard
  alias Bot.Discord.Infrastructure.SetupCardMessage

  require Logger

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def acknowledgement(_interaction, _button_id), do: %{type: 6}

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def handle(interaction, button_id, {:resolved, member, person}) do
    {:ok, event} = published(ButtonId.event_id(button_id), member, person)
    edit_card(interaction, event |> SetupCard.card() |> SetupCardMessage.edit())
  end

  # The event as published, or, when it is no longer a draft (a second
  # click, or two clicks racing), as it is now, read for the Person.
  defp published(event_id, member, person) do
    case server().publish_event(event_id, %{person_id: person.person_id, member: member}) do
      {:ok, event} -> {:ok, event}
      {:error, :not_a_draft} -> ReadEvent.run(server(), event_id, person)
    end
  end

  defp edit_card(interaction, edit) do
    case discord_api().edit_interaction_response(interaction, edit) do
      {:ok, _message} ->
        :ok

      {:error, why} ->
        Logger.error(
          "Could not redraw the setup card of the button interaction #{interaction.id} " <>
            "after publishing: #{inspect(why)}"
        )
    end
  end

  defp server, do: Application.fetch_env!(:bot, :server)

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end
