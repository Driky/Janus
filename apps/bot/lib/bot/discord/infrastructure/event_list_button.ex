defmodule Bot.Discord.Infrastructure.EventListButton do
  @moduledoc """
  The handler of the buttons under the event list (see
  `Bot.Discord.Domain.EventList`): Older (`list_older_events:<event_id>`),
  which shows the events drafted right before the oldest event of the
  page it sits under, and Newer (`list_newer_events:<event_id>`), which
  shows those drafted right after its newest, and Refresh
  (`refresh_event_list`, tied to no event), which shows the first page
  again. The list is a private card, a snapshot, so a click
  reads the page from the server at click time, for the Person who
  clicked, and redraws the list in place: it is acknowledged with a
  deferred update (type 6) of the message the button sits on.
  """

  @behaviour Bot.Discord.Infrastructure.ButtonHandler

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.EventList
  alias Bot.Discord.Infrastructure.ActingMember
  alias Bot.Discord.Infrastructure.EventListMessage

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def acknowledgement(_interaction, _button_id), do: {:answer_later, %{type: 6}}

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def handle(interaction, button_id, {:resolved, _member, person}) do
    %{server_id: server_id} = ActingMember.ids(interaction)
    which = which(ButtonId.action(button_id), ButtonId.event_id(button_id))
    {:ok, page} = server().list_events(server_id, person.person_id, which)
    edit = page |> EventList.card(card_of(which)) |> EventListMessage.edit()
    {:ok, _message} = discord_api().edit_interaction_response(interaction, edit)
    :done
  end

  # Each button says which page it shows by its action.
  @older EventList.older_action()
  @newer EventList.newer_action()
  @refresh EventList.refresh_action()

  defp which(@older, event_id), do: {:older_than, event_id}
  defp which(@newer, event_id), do: {:newer_than, event_id}
  defp which(@refresh, nil = _no_event), do: :first

  defp card_of(:first), do: :first
  defp card_of(_paged), do: :paged

  defp server, do: Application.fetch_env!(:bot, :server)

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end
