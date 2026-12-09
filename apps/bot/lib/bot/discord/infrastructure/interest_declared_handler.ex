defmodule Bot.Discord.Infrastructure.InterestDeclaredHandler do
  @moduledoc """
  The handler of `InterestDeclared`: a Person is on an event's roster,
  Interested, so the bot draws the event's forum post again
  (`Bot.Discord.Infrastructure.EventPosts`), whose status card shows the
  count the server gives now.
  """

  @behaviour Bot.Discord.Infrastructure.DomainEventHandler

  alias Bot.Discord.Infrastructure.EventPosts
  alias Janus.Client.InterestDeclared

  @impl true
  def handle_event(%InterestDeclared{data: %{event_id: event_id}}), do: EventPosts.draw(event_id)
end
