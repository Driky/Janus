defmodule Bot.Discord.Infrastructure.EventsCommand do
  @moduledoc """
  The handler of `/events`, which lists the events of the Discord server
  it runs in, privately (`Bot.Discord.Domain.EventList`). The command is
  acknowledged with a deferred private reply, then, with the Person
  resolved, the first page of the list is read from the server for them
  and the reply edited to show it
  (`Bot.Discord.Infrastructure.EventListMessage`).
  """

  @behaviour Bot.Discord.Infrastructure.CommandHandler

  alias Bot.Discord.Domain.EventList
  alias Bot.Discord.Infrastructure.ActingMember
  alias Bot.Discord.Infrastructure.CommandHandler
  alias Bot.Discord.Infrastructure.EventListMessage

  # Anyone may list the events they may see, but only in a Discord server
  # (context 0): the list is a Discord server's.
  @definition %{
    name: "events",
    description: "List the events of this Discord server, with your status in each",
    type: 1,
    contexts: [0]
  }

  @impl CommandHandler
  def definition, do: @definition

  @impl CommandHandler
  def acknowledgement(_interaction),
    do: {:answer_later, CommandHandler.deferred_private_response()}

  @impl CommandHandler
  def handle(interaction, {:resolved, _member, person}) do
    %{server_id: server_id} = ActingMember.ids(interaction)

    case server().list_events(server_id, person.person_id, :first) do
      {:ok, page} ->
        edit = page |> EventList.card(:first) |> EventListMessage.edit()
        {:ok, _message} = discord_api().edit_interaction_response(interaction, edit)
        :done

      {:error, reason} ->
        {:ok, _message} =
          discord_api().edit_interaction_response(interaction, %{
            content: EventList.not_shown(reason)
          })

        {:refused, reason}
    end
  end

  defp server, do: Application.fetch_env!(:bot, :server)

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end
