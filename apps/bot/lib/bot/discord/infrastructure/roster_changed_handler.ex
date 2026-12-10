defmodule Bot.Discord.Infrastructure.RosterChangedHandler do
  @moduledoc """
  The handler of `RosterChanged`: an event's roster changed, so the bot
  draws the event's forum post again (`Bot.Discord.Infrastructure.EventPosts`),
  whose status card shows the counts the server gives now.
  """

  @behaviour Bot.Discord.Infrastructure.DomainEventHandler

  alias Bot.Discord.Infrastructure.EventPosts
  alias Janus.Client.RosterChanged

  @impl true
  def handle_event(%RosterChanged{data: %{event_id: event_id}}), do: EventPosts.draw(event_id)
end
